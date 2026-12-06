import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

import 'markdown_docx.dart';

/// 一段带坐标的文字（PDFBox 的 `writeString` 回调，一个词/一段连续字符）。
class PdfBlock {
  PdfBlock(this.text, this.page, this.x, this.y, this.width, this.height);

  final String text;
  final int page;
  final double x;
  final double y;
  final double width;
  final double height;

  bool get isBlank => text.trim().isEmpty;

  @override
  String toString() => 'PdfBlock($text @$x,$y ${width}x$height)';
}

/// 用 PDF 文字坐标重建 Word：行内按 x 间距切格子，纵向按 x 对齐聚类成表格。
///
/// 为什么需要它：引擎的 Markdown 抽取只能认出"画了边框"的表格，
/// 而很多 PDF（LaTeX booktabs、WPS 里手画一条横线）没有任何边框，
/// 结果表格会被压成一行行文字。坐标在手就还能按版面把它拼回去。
class PdfLayoutDocx {
  static const _channel = MethodChannel('dimini/pdfpos');

  /// 从 PDF 取带坐标的文字块；取不到返回 null（比如平台通道不可用）。
  static Future<List<PdfBlock>?> extractBlocks(String pdfPath) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('positions', {'path': pdfPath});
      if (res == null) return null;
      final items = res['items'] as List<Object?>? ?? const [];
      final blocks = <PdfBlock>[];
      for (final raw in items) {
        final m = raw as Map<Object?, Object?>;
        final text = (m['t'] as String?) ?? '';
        if (text.trim().isEmpty) continue;
        blocks.add(PdfBlock(
          text.trim(),
          (m['p'] as num?)?.toInt() ?? 1,
          (m['x'] as num?)?.toDouble() ?? 0,
          (m['y'] as num?)?.toDouble() ?? 0,
          (m['w'] as num?)?.toDouble() ?? 0,
          (m['h'] as num?)?.toDouble() ?? 0,
        ));
      }
      return blocks.isEmpty ? null : blocks;
    } catch (e) {
      // 通道不可用或解析失败时静默退化到原生转换，但要留下日志方便排查。
      // ignore: avoid_print
      print('DIMINI|pdfpos failed: $e');
      return null;
    }
  }

  /// 生成 docx；没有可识别内容时返回 null。
  static Uint8List? build(List<PdfBlock> blocks) => buildWithStats(blocks)?.bytes;

  /// 生成 docx 并告诉调用方识别出多少张表格。
  ///
  /// 调用方需要这个数字来决定"用坐标重建"还是"退回 Markdown/原生"：
  /// 只有真的拼出表格时，坐标重建才比引擎的 Markdown 更有价值。
  static PdfDocxResult? buildWithStats(List<PdfBlock> blocks) {
    if (blocks.isEmpty) return null;
    final byPage = <int, List<PdfBlock>>{};
    for (final b in blocks) {
      byPage.putIfAbsent(b.page, () => []).add(b);
    }
    final body = StringBuffer();
    var wrote = 0;
    var tables = 0;
    for (final pageNo in byPage.keys.toList()..sort()) {
      final lines = _lines(byPage[pageNo]!);
      for (final seg in _segments(lines)) {
        if (seg.rows == null) {
          for (final line in seg.plainLines!) {
            final size = _sizeOf(line);
            body.write(MarkdownDocx.paragraphXml(
              line.cells.map((c) => c.text).join(' '),
              size: size,
              bold: size >= 26,
            ));
            wrote++;
          }
        } else {
          body.write(MarkdownDocx.tableXml(seg.rows!));
          tables++;
          wrote++;
        }
      }
      if (pageNo != byPage.keys.last) body.write(MarkdownDocx.paragraphXml(''));
    }
    if (wrote == 0) return null;
    return PdfDocxResult(MarkdownDocx.buildBody(body.toString()), tables);
  }

  // ---------------- 内部：行 / 格 / 段 ----------------

  static List<_Line> _lines(List<PdfBlock> blocks) {
    final sorted = [...blocks]..sort((a, b) => a.y == b.y ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
    final lines = <_Line>[];
    for (final b in sorted) {
      final tol = math.max(2.5, b.height * 0.55);
      if (lines.isNotEmpty && (b.y - lines.last.y).abs() <= tol) {
        lines.last.add(b);
      } else {
        lines.add(_Line(b.y, [b]));
      }
    }
    for (final l in lines) {
      l.cells.sort((a, b) => a.x.compareTo(b.x));
      l.mergeNearby();
    }
    return lines;
  }

  /// 把行序列切成"连续可成表的行组"和"普通行"。
  ///
  /// 判定要严：只看"多行、列数一致、列起点对齐"的连续行，否则标题/说明
  /// 这类恰好缩进对齐的段落也会被误并进表格。
  static List<_Segment> _segments(List<_Line> lines) {
    final segs = <_Segment>[];
    var i = 0;
    while (i < lines.length) {
      final group = _tableGroup(lines, i);
      if (group != null) {
        // 表格起点之前那些碰巧多文字块的行，仍然是普通段落，不能丢。
        for (var k = i; k < group.begin; k++) {
          segs.add(_Segment.plain([lines[k]]));
        }
        segs.add(_Segment.rows(group.rows));
        i = group.end;
        continue;
      }
      segs.add(_Segment.plain([lines[i]]));
      i++;
    }
    return segs;
  }

  /// 在 [start] 之后寻找第一段"连续、列数一致、竖向对齐"的行作为表格。
  ///
  /// 关键点：表格前面可能混着标题/说明这类碰巧有 2~3 个文字块的行，
  /// 所以逐行尝试起点，并且只吞掉真正属于表格的那些行（其余交给调用方当段落输出）。
  static _TableGroup? _tableGroup(List<_Line> lines, int start) {
    for (var s = start; s < lines.length - 1; s++) {
      final cols = lines[s].cells.length;
      if (cols < 2) break;
      var e = s;
      while (e < lines.length && lines[e].cells.length == cols) {
        e++;
      }
      if (e - s < 2) continue;
      if (!_columnsAligned(lines, s, e, cols)) continue;
      var begin = s;
      // 表头常常居中/加粗，列起点与表体略有偏差，单独把它收进来
      if (s > start) {
        final prev = lines[s - 1];
        final gap = (lines[s].y - prev.y).abs();
        final lineHeight = prev.cells.isEmpty ? 12.0 : prev.cells.first.height;
        if (prev.cells.length == cols && gap <= lineHeight * 2.2) begin = s - 1;
      }
      return _TableGroup(
        [for (var k = begin; k < e; k++) lines[k].cells.map((c) => c.text).toList()],
        e,
        begin,
      );
    }
    return null;
  }

  /// 每列起点在竖直方向上是否稳定（偏差 <= 14pt）。
  static bool _columnsAligned(List<_Line> lines, int start, int end, int cols) {
    var aligned = 0;
    for (var c = 0; c < cols; c++) {
      var lo = double.infinity;
      var hi = double.negativeInfinity;
      for (var k = start; k < end; k++) {
        final x = lines[k].cells[c].x;
        if (x < lo) lo = x;
        if (x > hi) hi = x;
      }
      if (hi - lo <= 14) aligned++;
    }
    return aligned >= math.max(2, cols - 1);
  }
  static int _sizeOf(_Line l) {
    final h = l.cells.isEmpty ? 12.0 : l.cells.first.height;
    // PDFBox 的 fontSize 是 pt，docx 用半磅
    return (h * 2).round().clamp(18, 44);
  }


}

class _Cell {
  _Cell(this.x, this.text, this.width, this.height);

  final double x;
  final String text;
  final double width;
  final double height;
}

class _Line {
  _Line(this.y, this.rawBlocks);

  final double y;
  final List<PdfBlock> rawBlocks;
  final List<_Cell> cells = [];

  void add(PdfBlock b) => rawBlocks.add(b);

  void mergeNearby() {
    for (final b in rawBlocks) {
      if (cells.isEmpty) {
        cells.add(_Cell(b.x, b.text, b.width, b.height));
        continue;
      }
      final last = cells.last;
      final gap = b.x - (last.x + last.width);
      final sameWord = gap < math.max(1.5, b.height * 0.28);
      if (sameWord) {
        cells[cells.length - 1] = _Cell(last.x, '${last.text}${b.text}', last.width + gap + b.width, last.height);
      } else {
        cells.add(_Cell(b.x, b.text, b.width, b.height));
      }
    }
  }
}

class _Segment {
  _Segment.rows(this.rows) : plainLines = null;

  _Segment.plain(List<_Line> lines)
      : rows = null,
        plainLines = lines;

  final List<List<String>>? rows;
  final List<_Line>? plainLines;
}

/// 坐标重建的结果：docx 字节 + 识别出的表格数。
class PdfDocxResult {
  PdfDocxResult(this.bytes, this.tables);

  final Uint8List bytes;
  final int tables;
}

class _TableGroup {
  _TableGroup(this.rows, this.end, this.begin);

  final List<List<String>> rows;
  final int end;
  final int begin;
}
