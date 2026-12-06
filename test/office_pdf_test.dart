// 主机侧回归测试：直接跑 OfficePdf 渲染器，把结果写到 build/office_test 下，
// 便于用 PDF 文本/图形检查排版（不依赖真机）。
import 'dart:io';

import 'package:dimini_app/services/office_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('docx/pptx/xlsx 渲染成 PDF', () async {
    final outDir = Directory('build/office_test');
    outDir.createSync(recursive: true);
    const base = 'test/fixtures/office';
    final cases = {
      'cn.docx': OfficeKind.docx,
      'cn.pptx': OfficeKind.pptx,
      'cn.xlsx': OfficeKind.xlsx,
    };
    for (final entry in cases.entries) {
      final input = File('$base/${entry.key}').readAsBytesSync();
      final pdf = await OfficePdf.convert(input, entry.value);
      final out = File('${outDir.path}/${entry.key}.pdf')
        ..writeAsBytesSync(pdf, flush: true);
      // ignore: avoid_print
      print('RENDER|${entry.key}|${pdf.length}|${out.path}');
      expect(pdf.length, greaterThan(1000));
      // PDF 头必须是 %PDF-1.x
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    }
  });
}
