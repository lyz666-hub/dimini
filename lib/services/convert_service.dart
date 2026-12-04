import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'docx_builder.dart';
import 'pdf_ocr.dart';
import 'pptx_builder.dart';

class ConvertTarget {
  final String id;
  final String label;
  final String outputExt;
  final List<String> accept;
  final bool multiple;
  const ConvertTarget(this.id, this.label, this.outputExt, this.accept, {this.multiple = false});
}

class ConvertTargets {
  static const pdf = ['pdf'];
  static const office = ['docx', 'pptx', 'xlsx'];
  static const image = ['jpg', 'jpeg', 'png', 'webp'];
  static const video = ['mp4', 'mkv', 'mov', 'webm', 'avi', 'flv', 'wmv', 'm4v', '3gp'];
  static const audio = ['mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg', 'opus'];

  static const all = [
    ConvertTarget('pdf_to_docx', 'PDF 转 Word', 'docx', pdf),
    ConvertTarget('docx_to_pdf', 'Word 转 PDF', 'pdf', ['docx']),
    ConvertTarget('pdf_to_pptx', 'PDF 转 PPT', 'pptx', pdf),
    ConvertTarget('pptx_to_pdf', 'PPT 转 PDF', 'pdf', ['pptx']),
    ConvertTarget('pdf_to_xlsx', 'PDF 转 Excel', 'xlsx', pdf),
    ConvertTarget('xlsx_to_pdf', 'Excel 转 PDF', 'pdf', ['xlsx']),
    ConvertTarget('images_to_pdf', '图片转 PDF', 'pdf', image, multiple: true),
    ConvertTarget('image_format', '图片换格式', '', image, multiple: true),
    ConvertTarget('video_to_mp4', '视频转 MP4', 'mp4', video),
    ConvertTarget('audio_to_mp3', '音频转 MP3', 'mp3', audio),
  ];

  static ConvertTarget byId(String id) => all.firstWhere((t) => t.id == id);
}

class ConvertService {
  Future<String> convert(
    List<String> inputs,
    String outputDir,
    ConvertTarget target, {
    String imageFormat = 'jpg',
    String pptxMode = 'layout',
    void Function(String message)? onLog,
  }) async {
    Directory(outputDir).createSync(recursive: true);
    final first = inputs.first;
    final name = p.basenameWithoutExtension(first);
    final out = p.join(outputDir, '$name.${target.outputExt.isEmpty ? imageFormat : target.outputExt}');
    switch (target.id) {
      case 'pdf_to_docx':
        return _pdfToDocx(first, out, onLog);
      case 'pdf_to_pptx':
        return pptxMode == 'layout'
            ? _pdfToPptxLayout(first, out, onLog)
            : _office(first, out, toPdf: false, format: PdfOfficeFormat.pptx, onLog: onLog);
      case 'pdf_to_xlsx':
        return _office(first, out, toPdf: false, format: _fmt(target.id), onLog: onLog);
      case 'docx_to_pdf':
      case 'pptx_to_pdf':
      case 'xlsx_to_pdf':
        return _office(first, out, toPdf: true, format: _fmt(target.id), onLog: onLog);
      case 'images_to_pdf':
        return _imagesToPdf(inputs, out, onLog);
      case 'image_format':
        return _imageFormat(first, inputs.length == 1 ? out : p.join(outputDir, '$name.$imageFormat'), imageFormat, onLog);
      case 'video_to_mp4':
        return _videoMp4(first, out, onLog);
      case 'audio_to_mp3':
        return _audioMp3(first, out, onLog);
    }
    throw Exception('未知的转换类型');
  }

  /// PDF 转 Word：有文字层直接转；扫描版（没文字层）先 OCR 识别再生成 Word
  Future<String> _pdfToDocx(String input, String out, void Function(String)? onLog) async {
    final bytes = await File(input).readAsBytes();
    final pdf = Pdf();
    final source = MemorySource(Uint8List.fromList(bytes));
    try {
      final info = await pdf.info(PdfInput(source));
      final text = await pdf.readOnce(PdfInput(source)).text(format: PdfExtractionFormat.plain);
      if (text.trim().length >= 40) {
        onLog?.call('PDF 带文字层，直接转为 Word');
        final sink = MemorySink();
        await pdf.convertToOffice(PdfInput(source), sink, format: PdfOfficeFormat.docx);
        await File(out).writeAsBytes(sink.takeBytes());
        return out;
      }
      onLog?.call('这是扫描版 PDF，正在识别文字（共 ${info.pageCount} 页）');
    } finally {
      pdf.dispose();
    }
    final paragraphs = await PdfOcr().extractParagraphs(input, pageCount: await _pageCount(input), onLog: onLog);
    if (paragraphs == null || paragraphs.isEmpty) {
      throw Exception('没有识别到文字，请确认 PDF 里有清晰的文字内容');
    }
    onLog?.call('识别完成，正在生成 Word');
    await File(out).writeAsBytes(DocxBuilder.build(paragraphs));
    return out;
  }

  Future<int> _pageCount(String input) async {
    final pdf = Pdf();
    try {
      final info = await pdf.info(PdfInput(MemorySource(Uint8List.fromList(await File(input).readAsBytes()))));
      return info.pageCount;
    } finally {
      pdf.dispose();
    }
  }

  /// PDF 转 PPT（版式保真）：每页按 150dpi 渲染成图，铺满一页幻灯片，版式和 PDF 完全一致
  Future<String> _pdfToPptxLayout(String input, String out, void Function(String)? onLog) async {
    final source = MemorySource(Uint8List.fromList(await File(input).readAsBytes()));
    final pages = <Uint8List>[];
    var w = 0, h = 0;
    final pdf = Pdf();
    try {
      final count = (await pdf.info(PdfInput(source))).pageCount;
      for (var i = 0; i < count; i++) {
        onLog?.call('正在生成第 ${i + 1}/$count 页');
        final bmp = await pdf.readOnce(PdfInput(source)).bitmap(i, size: const PdfRenderSize.dpi(150));
        pages.add(bmp.bytes);
        if (i == 0) {
          w = bmp.width;
          h = bmp.height;
        }
      }
    } finally {
      pdf.dispose();
    }
    if (pages.isEmpty) throw Exception('PDF 没有可转换的页面');
    onLog?.call('正在打包 PPTX');
    await File(out).writeAsBytes(PptxBuilder.build(pages, widthPx: w, heightPx: h));
    return out;
  }

  PdfOfficeFormat _fmt(String id) => switch (id) {
        'pdf_to_docx' || 'docx_to_pdf' => PdfOfficeFormat.docx,
        'pdf_to_pptx' || 'pptx_to_pdf' => PdfOfficeFormat.pptx,
        _ => PdfOfficeFormat.xlsx,
      };

  Future<String> _office(String input, String out,
      {required bool toPdf, required PdfOfficeFormat format, void Function(String)? onLog}) async {
    final bytes = await File(input).readAsBytes();
    final pdf = Pdf();
    final sink = MemorySink();
    try {
      if (toPdf) {
        onLog?.call('正在把 ${p.extension(input).toUpperCase()} 转为 PDF');
        await pdf.convertFromOffice(MemorySource(Uint8List.fromList(bytes)), sink, format: format);
      } else {
        onLog?.call('正在提取 PDF 内容，生成 ${format.wire.toUpperCase()}');
        await pdf.convertToOffice(PdfInput(MemorySource(Uint8List.fromList(bytes))), sink, format: format);
      }
    } finally {
      pdf.dispose();
    }
    final result = sink.takeBytes();
    if (result.isEmpty) throw Exception('转换失败，文件内容无法识别');
    await File(out).writeAsBytes(result);
    return out;
  }

  Future<String> _imagesToPdf(List<String> inputs, String out, void Function(String)? onLog) async {
    final pdf = Pdf();
    final sink = MemorySink();
    try {
      final sources = <MemorySource>[];
      for (final i in inputs) {
        sources.add(MemorySource(Uint8List.fromList(await File(i).readAsBytes())));
      }
      onLog?.call('正在把 ${inputs.length} 张图片合成 PDF');
      await pdf.imagesToPdf(sources, sink);
    } finally {
      pdf.dispose();
    }
    await File(out).writeAsBytes(sink.takeBytes());
    return out;
  }

  Future<String> _imageFormat(String input, String out, String fmt, void Function(String)? onLog) async {
    onLog?.call('正在转换为 ${fmt.toUpperCase()}');
    final result = await FlutterImageCompress.compressAndGetFile(
      input,
      out,
      quality: 92,
      format: fmt == 'png'
          ? CompressFormat.png
          : fmt == 'webp'
              ? CompressFormat.webp
              : CompressFormat.jpeg,
      minWidth: 10000,
      minHeight: 10000,
    );
    if (result == null) throw Exception('图片转换失败');
    return out;
  }

  Future<String> _videoMp4(String input, String out, void Function(String)? onLog) async {
    onLog?.call('正在把视频转为 MP4');
    await _ffmpeg('-y -i "${input.replaceAll('"', r'\"')}" -c:v libx264 -crf 23 -preset ultrafast -c:a aac -b:a 192k -sn -dn -movflags +faststart "$out"');
    return out;
  }

  Future<String> _audioMp3(String input, String out, void Function(String)? onLog) async {
    onLog?.call('正在把音频转为 MP3');
    await _ffmpeg('-y -i "${input.replaceAll('"', r'\"')}" -c:a libmp3lame -b:a 320k "$out"');
    return out;
  }

  Future<void> _ffmpeg(String cmd) async {
    final done = Completer<FFmpegSession>();
    FFmpegKit.executeAsync(cmd, (s) => done.complete(s), null, (Statistics _) {});
    final session = await done.future;
    if (!ReturnCode.isSuccess(await session.getReturnCode())) {
      throw Exception('FFmpeg 转换失败');
    }
  }
}
