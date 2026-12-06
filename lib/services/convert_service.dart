import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/statistics.dart';
import 'package:archive/archive.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'docx_builder.dart';
import 'markdown_docx.dart';
import 'pdf_layout_docx.dart';
import 'office_pdf.dart';
import 'pdf_ocr.dart';
import 'pptx_builder.dart';
import 'text_pptx.dart';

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
    ConvertTarget('docx_to_pdf', 'Word 转 PDF', 'pdf', ['docx', 'doc']),
    ConvertTarget('pdf_to_pptx', 'PDF 转 PPT', 'pptx', pdf),
    ConvertTarget('pptx_to_pdf', 'PPT 转 PDF', 'pdf', ['pptx', 'ppt']),
    ConvertTarget('pdf_to_xlsx', 'PDF 转 Excel', 'xlsx', pdf),
    ConvertTarget('xlsx_to_pdf', 'Excel 转 PDF', 'pdf', ['xlsx', 'xls']),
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
            : _pdfToPptxText(first, out, onLog);
      case 'pdf_to_xlsx':
        return _officeSafe(first, out, toPdf: false, format: _fmt(target.id), onLog: onLog);
      case 'docx_to_pdf':
      case 'pptx_to_pdf':
      case 'xlsx_to_pdf':
        return _officeToPdf(first, out, target.id, onLog);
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

  /// PDF 转 Word：优先按 Markdown 结构重建（保住标题/列表/表格），
  /// 结构太简单时才回退原生转换；扫描版（没文字层）先 OCR 再生成 Word。
  Future<String> _pdfToDocx(String input, String out, void Function(String)? onLog) async {
    final bytes = await File(input).readAsBytes();
    final pdf = Pdf();
    final source = MemorySource(Uint8List.fromList(bytes));
    try {
      final info = await pdf.info(PdfInput(source));
      final text = await pdf.readOnce(PdfInput(source)).text(format: PdfExtractionFormat.plain);
      if (text.trim().length >= 40) {
        final markdown = await pdf
            .readOnce(PdfInput(source))
            .text(pages: const PdfPages.all(), format: PdfExtractionFormat.markdown);
        // 先用 PDF 文字坐标按版面重建：能拼出表格时优先用它（引擎的
        // Markdown 只认"画了边框"的表格，无边框表格会被压成一行行文字）。
        final blocks = await PdfLayoutDocx.extractBlocks(input);
        final layout = blocks == null ? null : PdfLayoutDocx.buildWithStats(blocks);
        if (layout != null && layout.tables > 0) {
          onLog?.call('PDF 带文字层，按文字坐标重建 Word（识别到 ${layout.tables} 张表格）');
          await File(out).writeAsBytes(layout.bytes);
          return out;
        }
        if (markdown.trim().isNotEmpty && MarkdownDocx.looksStructured(markdown)) {
          onLog?.call('PDF 带文字层，按原排版重建 Word（保留标题与表格）');
          await File(out).writeAsBytes(MarkdownDocx.build(markdown));
          return out;
        }
        if (layout != null) {
          onLog?.call('PDF 带文字层，按文字坐标重建 Word');
          await File(out).writeAsBytes(layout.bytes);
          return out;
        }
        onLog?.call('PDF 带文字层，直接转为 Word');
        final sink = MemorySink();
        await pdf.convertToOffice(PdfInput(source), sink, format: PdfOfficeFormat.docx);
        await File(out).writeAsBytes(sink.takeBytes());
        return out;      }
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

  /// Office → PDF：走自研 OOXML 排版 + 内嵌中文字体。
  /// native 的 convertFromOffice 只用 WinAnsi 的 base14 字体，中文会全部变成 `?`
  /// （用户看到的"小方块"），所以这里不再用它，失败才回退。
  ///
  /// 图片错误不再回退：office_pdf 内部已经把不支持的图片转 PNG 或跳过，还能抛到
  /// 这里说明整份文档确实排不出来，native 同样写不出这些图，只会再报一次英文错。
  Future<String> _officeToPdf(String input, String out, String targetId, void Function(String)? onLog) async {
    final kind = switch (targetId) {
      'docx_to_pdf' => OfficeKind.docx,
      'pptx_to_pdf' => OfficeKind.pptx,
      _ => OfficeKind.xlsx,
    };
    try {
      final sniffed = await sniffOfficeKind(input);
      final realKind = sniffed ?? kind;
      onLog?.call('正在解析 ${p.basename(input)} 并重新排版');
      final data = await OfficePdf.convert(await File(input).readAsBytes(), realKind, log: onLog);
      await File(out).writeAsBytes(data, flush: true);
      return out;
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      // 图片格式问题：office_pdf 已经尽量转码/跳过，走到这里说明连正文都没排出来，
      // 回退 native 必然同样失败，直接给一句中文，别把 "Unsupported image format" 漏给用户。
      if (_isImageProblem(msg)) {
        throw Exception('文档里有不支持格式的图片，已尝试自动跳过，但整份文件仍无法转换。'
            '请用 Office 或 WPS 打开后“另存为”一份再试。');
      }
      // 格式本身不对（旧版 .doc/.ppt、坏包）就别再兜底了：内置转换同样解不开，
      // 只会把报错拖得更长，直接把这句话抛给界面。
      if (msg.contains('旧版') || msg.contains('不是有效') || msg.contains('已损坏') || msg.contains('转换失败')) {
        throw Exception(msg);
      }
      onLog?.call('自研排版失败，回退内置转换：$msg');
      try {
        return await _office(input, out, toPdf: true, format: _fmt(targetId), onLog: onLog);
      } catch (e2) {
        throw Exception(_humanError(e2));
      }
    }
  }

  /// 按文件头判断 Office 文档真实类型。
  ///
  /// 扩展名并不可靠：有的 .ppt 其实是 OOXML（PK 头），也有的 .pptx 是旧版二进制
  /// （OLE 头）。这里以内容为准，认不出来再退回调用方按扩展名推断的类型。
  static Future<OfficeKind?> sniffOfficeKind(String path) async {
    final raf = await File(path).open();
    List<int> head;
    try {
      head = await raf.read(8);
    } finally {
      await raf.close();
    }
    if (head.length >= 8 &&
        head[0] == 0xD0 &&
        head[1] == 0xCF &&
        head[2] == 0x11 &&
        head[3] == 0xE0) {
      throw Exception(
        '这是旧版 Office 二进制格式（.doc / .xls / .ppt），安卓端没有内置它的排版引擎。'
        '请点「用其他应用打开」，在 WPS 或 Office 里「另存为」 .docx / .xlsx / .pptx，再回来转换。',
      );
    }
    if (head.length < 2 || head[0] != 0x50 || head[1] != 0x4B) return null;
    final bytes = await File(path).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes, verify: false);
    for (final f in archive.files) {
      final n = f.name;
      if (n.startsWith('word/')) return OfficeKind.docx;
      if (n.startsWith('ppt/')) return OfficeKind.pptx;
      if (n.startsWith('xl/')) return OfficeKind.xlsx;
    }
    return null;
  }

  /// 判断异常是不是"图片格式不受支持"这一类（不同引擎措辞不同，统一兜住）。
  bool _isImageProblem(String message) {
    final s = message.toLowerCase();
    return s.contains('unsupported image') ||
        s.contains('image error') ||
        s.contains('image format') ||
        s.contains('unable to guess the image type') ||
        s.contains('unable to decode') ||
        s.contains('unable decode') ||
        s.contains('decode the image') ||
        s.contains('invalid image') ||
        s.contains('invalid png') ||
        s.contains('invalid jpeg');
  }

  /// 把底层英文异常翻译成用户看得懂的一句中文（界面 toast 只能出现中文）。
  String _humanError(Object e) {
    final raw = e.toString().replaceFirst('Exception: ', '');
    final s = raw.toLowerCase();
    if (_isImageProblem(raw)) {
      return '文档里有图片格式不受支持，已自动跳过（其它内容已尽量保留）。';
    }
    if (RegExp(r'\bold\b').hasMatch(s) || RegExp(r'\bole\b').hasMatch(s) || raw.contains('D0 CF') || raw.contains('D0CF')) {
      return '这是旧版 Office 二进制格式（.doc/.xls/.ppt）。请用 Office 或 WPS 打开后'
          '“另存为” .docx / .xlsx / .pptx，再回来转换。';
    }
    var first = raw.split('\n').first.trim();
    if (first.startsWith('PdfEngineFailed')) {
      first = first.substring('PdfEngineFailed'.length).trim();
    }
    if (first.length > 120) first = '${first.substring(0, 120)}…';
    return '转换失败：文档结构异常（$first）';
  }

  /// PDF 转 PPT（文字可编辑）：每页文字放进一张幻灯片，而不是全部塞进一个文本框
  Future<String> _pdfToPptxText(String input, String out, void Function(String)? onLog) async {
    final bytes = await File(input).readAsBytes();
    final pdf = Pdf();
    final pages = <List<String>>[];
    try {
      final info = await pdf.info(PdfInput(MemorySource(Uint8List.fromList(bytes))));
      // 一次抽出全文再按换页符切分：逐页抽取的 pageCount/single(index) 在个别
      // PDF 上会退化成一页（整篇文字塞进第 1 页），切分能保住真实页数。
      var count = info.pageCount;
      var chunks = <String>[];
      try {
        final all = await pdf
            .readOnce(PdfInput(MemorySource(Uint8List.fromList(bytes))))
            .text(format: PdfExtractionFormat.plain);
        chunks = all.split('\f');
      } catch (_) {
        chunks = <String>[];
      }
      if (chunks.length > 1) count = chunks.length;
      var emptyPages = 0;
      for (var i = 0; i < count; i++) {
        onLog?.call('正在提取第 ${i + 1}/$count 页文字');
        String text;
        if (chunks.length == count) {
          text = chunks[i];
        } else {
          try {
            text = await pdf
                .readOnce(PdfInput(MemorySource(Uint8List.fromList(bytes))))
                .text(pages: PdfPages.single(i), format: PdfExtractionFormat.plain);
          } catch (_) {
            text = '';
          }
        }
        final lines = text
            .split('\n')
            .map((s) => s.trimRight())
            .where((s) => s.trim().isNotEmpty)
            .toList();
        if (lines.isEmpty) emptyPages++;
        pages.add(lines);
      }
      onLog?.call('页数：$count，文本页 ${pages.where((p) => p.isNotEmpty).length}，空页 $emptyPages');
      if (emptyPages == count) {
        // 整份都没有文字层：走 OCR，每页的识别段落放进对应幻灯片
        onLog?.call('PDF 没有文字层，正在 OCR 识别');
        final paragraphs = await PdfOcr().extractParagraphs(input, pageCount: count, onLog: onLog);
        if (paragraphs == null || paragraphs.isEmpty) {
          throw Exception('没有识别到文字，请确认 PDF 里有清晰的文字内容');
        }
        final perPage = (paragraphs.length / count).ceil();
        for (var i = 0; i < count; i++) {
          final start = i * perPage;
          final end = (start + perPage).clamp(0, paragraphs.length);
          pages[i] = start < paragraphs.length ? paragraphs.sublist(start, end) : <String>[];
        }
      }
    } finally {
      pdf.dispose();
    }
    onLog?.call('正在生成 PPTX（${pages.length} 页，文字可编辑）');
    await File(out).writeAsBytes(TextPptxBuilder.build(pages, widthPt: 595.28, heightPt: 841.89));
    return out;
  }
  PdfOfficeFormat _fmt(String id) => switch (id) {
        'pdf_to_docx' || 'docx_to_pdf' => PdfOfficeFormat.docx,
        'pdf_to_pptx' || 'pptx_to_pdf' => PdfOfficeFormat.pptx,
        _ => PdfOfficeFormat.xlsx,
      };

  Future<String> _officeSafe(String input, String out,
      {required bool toPdf, required PdfOfficeFormat format, void Function(String)? onLog}) async {
    try {
      return await _office(input, out, toPdf: toPdf, format: format, onLog: onLog);
    } catch (e) {
      throw Exception(_humanError(e));
    }
  }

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
