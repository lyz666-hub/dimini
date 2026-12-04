import 'dart:io';

import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';

/// 扫描版 PDF 没有文字层时：把每页渲染成图片 → 本地 OCR 识别 → 拼成段落
class PdfOcr {
  Future<List<String>?> extractParagraphs(
    String pdfPath, {
    required int pageCount,
    void Function(String message)? onLog,
  }) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
    final tmp = await getTemporaryDirectory();
    final pdf = Pdf();
    final paragraphs = <String>[];
    try {
      for (var i = 0; i < pageCount; i++) {
        onLog?.call('OCR 识别中 第 ${i + 1}/$pageCount 页');
        final bmp = await pdf.readOnce(PdfInput(await FileSource.open(File(pdfPath))))
            .bitmap(i, size: const PdfRenderSize.dpi(160));
        final png = p.join(tmp.path, 'ocr_$i.png');
        await File(png).writeAsBytes(bmp.bytes);
        final result = await recognizer.processImage(InputImage.fromFilePath(png));
        await File(png).delete();
        for (final block in result.blocks) {
          final text = block.lines.map((l) => l.text).join('');
          if (text.trim().isNotEmpty) paragraphs.add(text.trim());
        }
      }
    } finally {
      recognizer.close();
      pdf.dispose();
    }
    return paragraphs;
  }
}
