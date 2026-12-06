import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 把 PDF 解析出的 Markdown 转成 .docx。
///
/// 为什么要这条路：原生 `convertToOffice` 只能输出"一段一段的纯文字"，
/// 表格会被压成一行（`姓名科目成绩 张三软件工程92 …`），完全没法用。
/// PDF 引擎本身能给出带标题层级和表格的 Markdown（`PdfExtractionFormat.markdown`），
/// 这里把 Markdown 重新排成 Word 的段落 / 标题 / 列表 / 表格，结构就能保住。
class MarkdownDocx {
  static Uint8List build(String markdown) {
    final body = _blocks(markdown.split('\n'));
    return buildBody(body);
  }

  /// 用已经拼好的 `<w:body>` 片段生成 docx（PDF 坐标重建走这条路）。
  static Uint8List buildBody(String body) {
    final files = <String, String>{
      '[Content_Types].xml': _contentTypes,
      '_rels/.rels': _rels,
      'word/_rels/document.xml.rels': _docRels,
      'word/document.xml': _doc(body),
    };
    final archive = Archive();
    files.forEach((name, content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    });
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// 供"按坐标重建"复用的两个片段生成器。
  static String tableXml(List<List<String>> rows) => _table(rows);

  static String paragraphXml(String text,
          {int size = 24, bool bold = false, int indent = 0, String? align}) =>
      _p(_inline(text), size: size, bold: bold, indent: indent, align: align);

  /// 有没有结构（标题/表格/列表）——没有的话走原生转换反而更省事。
  static bool looksStructured(String markdown) {
    final lines = markdown.split('\n');
    var tableRows = 0;
    for (final line in lines) {
      final t = line.trim();
      if (t.startsWith('#')) return true;
      if (t.startsWith('|') && t.endsWith('|')) tableRows++;
      if (RegExp(r'^([-*+]|\d+\.)\s+\S').hasMatch(t)) return true;
    }
    return tableRows >= 3;
  }

  static String _blocks(List<String> lines) {
    final out = StringBuffer();
    var i = 0;
    while (i < lines.length) {
      final raw = lines[i];
      final line = raw.trimRight();
      final t = line.trim();

      // 空行
      if (t.isEmpty) {
        i++;
        continue;
      }

      // 代码块：原样保留成等宽段落
      if (t.startsWith('```')) {
        i++;
        final code = <String>[];
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          code.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        for (final c in code) {
          out.write(_p(c, mono: true));
        }
        continue;
      }

      // 表格：连续的 | ... | 行
      if (t.startsWith('|') && t.endsWith('|')) {
        final rows = <List<String>>[];
        while (i < lines.length) {
          final row = lines[i].trim();
          if (!(row.startsWith('|') && row.endsWith('|'))) break;
          i++;
          final cells = _cells(row);
          // 分隔行 |---|---|
          if (cells.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c.trim()))) continue;
          rows.add(cells);
        }
        out.write(_table(rows));
        continue;
      }

      // 标题
      final h = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(t);
      if (h != null) {
        out.write(_heading(_inline(h.group(2)!.trim()), h.group(1)!.length));
        i++;
        continue;
      }

      // 分隔线
      if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(t)) {
        out.write(_p(''));
        i++;
        continue;
      }

      // 引用
      if (t.startsWith('>')) {
        final buf = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          buf.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        out.write(_p(_inline(buf.join(' ')), indent: 360, italic: true));
        continue;
      }

      // 列表
      final li = RegExp(r'^([-*+]|\d+\.)\s+(.*)$').firstMatch(t);
      if (li != null) {
        final ordered = RegExp(r'^\d+\.').hasMatch(li.group(1)!);
        final content = _inline(li.group(2)!.trim());
        out.write(_p(content, bullet: ordered ? null : '•', numbered: ordered ? '${li.group(1)!.replaceAll('.', '')}. ' : null));
        i++;
        continue;
      }

      // 普通段落：连续的文本行合成一段
      final buf = <String>[];
      while (i < lines.length) {
        final cur = lines[i].trim();
        if (cur.isEmpty ||
            cur.startsWith('|') ||
            cur.startsWith('#') ||
            cur.startsWith('>') ||
            cur.startsWith('```') ||
            RegExp(r'^([-*+]|\d+\.)\s+').hasMatch(cur) ||
            RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(cur)) {
          break;
        }
        buf.add(cur);
        i++;
      }
      if (buf.isNotEmpty) out.write(_p(_inline(buf.join(' '))));
    }
    return out.toString();
  }

  static List<String> _cells(String row) {
    var cell = row.trim();
    if (cell.startsWith('|')) cell = cell.substring(1);
    if (cell.endsWith('|')) cell = cell.substring(0, cell.length - 1);
    return cell.split('|').map((c) => _inline(c.trim())).toList();
  }

  /// 去掉 markdown 行内标记（**加粗**、`代码`、[文本](链接)），保留纯文字
  static String _inline(String s) {
    var t = s;
    t = t.replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1)!);
    t = t.replaceAll('**', '').replaceAll('__', '').replaceAll('`', '');
    t = t.replaceAllMapped(RegExp(r'(?<![\w*])\*([^*]+)\*(?![\w*])'), (m) => m.group(1)!);
    return t;
  }

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static const _fontAttrs = '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="宋体"/>';

  static String _run(String text, {bool bold = false, bool italic = false, bool mono = false, int size = 24, String? color}) {
    final rpr = StringBuffer('<w:rPr>')
      ..write(mono ? '<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas" w:eastAsia="宋体"/>' : _fontAttrs)
      ..write('<w:sz w:val="$size"/>')
      ..write(bold ? '<w:b/>' : '')
      ..write(italic ? '<w:i/>' : '')
      ..write(color == null ? '' : '<w:color w:val="$color"/>')
      ..write('</w:rPr>');
    return '<w:r>$rpr<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';
  }

  static String _p(
    String text, {
    int size = 24,
    bool bold = false,
    bool italic = false,
    bool mono = false,
    String? bullet,
    String? numbered,
    int indent = 0,
    String? align,
    int spacingAfter = 80,
  }) {
    final prefix = bullet ?? numbered ?? '';
    final ppr = StringBuffer('<w:pPr>')
      ..write('<w:spacing w:after="$spacingAfter" w:line="300" w:lineRule="auto"/>')
      ..write(align == null ? '' : '<w:jc w:val="$align"/>')
      ..write(indent > 0 ? '<w:ind w:left="$indent"/>' : '')
      ..write('</w:pPr>');
    return '<w:p>$ppr${prefix.isEmpty ? '' : _run(prefix, size: size, bold: bold)}${_run(text, size: size, bold: bold, italic: italic, mono: mono)}</w:p>';
  }

  static String _heading(String text, int level) {
    final size = switch (level) { 1 => 40, 2 => 34, 3 => 30, 4 => 28, _ => 26 };
    return _p(text, size: size, bold: true, spacingAfter: 140);
  }

  static String _table(List<List<String>> rows) {
    if (rows.isEmpty) return '';
    final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    const widths = 9000;
    final sb = StringBuffer('<w:tbl><w:tblPr>')
      ..write('<w:tblW w:w="$widths" w:type="dxa"/>')
      ..write('<w:tblBorders>')
      ..write('<w:top w:val="single" w:sz="6" w:space="0" w:color="8C8C8C"/>')
      ..write('<w:left w:val="single" w:sz="6" w:space="0" w:color="8C8C8C"/>')
      ..write('<w:bottom w:val="single" w:sz="6" w:space="0" w:color="8C8C8C"/>')
      ..write('<w:right w:val="single" w:sz="6" w:space="0" w:color="8C8C8C"/>')
      ..write('<w:insideH w:val="single" w:sz="6" w:space="0" w:color="8C8C8C"/>')
      ..write('<w:insideV w:val="single" w:sz="6" w:space="0" w:color="8C8C8C"/>')
      ..write('</w:tblBorders></w:tblPr>')
      ..write('<w:tblGrid>');
    for (var c = 0; c < cols; c++) {
      sb.write('<w:gridCol w:w="${(widths / cols).round()}"/>');
    }
    sb.write('</w:tblGrid>');
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final header = r == 0;
      sb.write('<w:tr>');
      for (var c = 0; c < cols; c++) {
        final text = c < row.length ? row[c] : '';
        sb.write('<w:tc><w:tcPr><w:tcW w:w="${(widths / cols).round()}" w:type="dxa"/>');
        sb.write(header ? '<w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/>' : '');
        sb.write('</w:tcPr>');
        sb.write(_p(text, size: 20, bold: header, spacingAfter: 20));
        sb.write('</w:tc>');
      }
      sb.write('</w:tr>');
    }
    sb.write('</w:tbl>');
    // 表格后面留一点空隙，避免和下一段贴在一起
    sb.write(_p('', spacingAfter: 40));
    return sb.toString();
  }

  static String _doc(String body) => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr></w:body></w:document>';

  static const _contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>';

  static const _rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  static const _docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"></Relationships>';
}
