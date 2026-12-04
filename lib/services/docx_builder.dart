import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 用最简结构生成一个能被 Word / WPS 正常打开的 .docx（每段一个段落）
class DocxBuilder {
  static Uint8List build(List<String> paragraphs) {
    final body = paragraphs
        .map((t) => '<w:p><w:r><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="宋体"/>'
            '<w:sz w:val="24"/></w:rPr><w:t xml:space="preserve">${_escape(t)}</w:t></w:r></w:p>')
        .join();
    final archive = Archive()
      ..addFile(ArchiveFile('[Content_Types].xml', utf8.encode(_contentTypes).length, utf8.encode(_contentTypes)))
      ..addFile(ArchiveFile('_rels/.rels', utf8.encode(_rels).length, utf8.encode(_rels)))
      ..addFile(ArchiveFile('word/_rels/document.xml.rels', utf8.encode(_docRels).length, utf8.encode(_docRels)))
      ..addFile(ArchiveFile('word/document.xml', utf8.encode(_doc(body)).length, utf8.encode(_doc(body))));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  static String _escape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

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

  static String _doc(String body) => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr></w:body></w:document>';
}
