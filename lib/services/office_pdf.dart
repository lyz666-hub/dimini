import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:xml/xml.dart';

/// 需要转成 PDF 的 Office 格式
enum OfficeKind { docx, pptx, xlsx }

/// 渲染时用到的三份字体字节：西文常规 / 西文粗体 / CJK 回退。
class _OfficeFonts {
  const _OfficeFonts(this.latin, this.latinBold, this.cjk);

  final Uint8List latin;
  final Uint8List latinBold;
  final Uint8List cjk;
}

/// 纯 Dart 的 Office → PDF 渲染器。
///
/// 为什么不复用 native 的 `convertFromOffice`：它只支持 WinAnsi 编码的 base14
/// 字体，中文会被写成 `?`（Word 里看就是小方块）。这里直接解析 OOXML，
/// 用内嵌 CJK TrueType 字体（dart_pdf 会按用到的字形子集化）重新排版输出。
class OfficePdf {
  static int _pageCount = 0;

  /// 拉丁字母 / 数字 / 西文标点：DejaVu Sans（TTF，可嵌入并被 pdf_oxide 正常渲染）
  static const latinAsset = 'assets/fonts/DejaVuSans.ttf';
  static const latinBoldAsset = 'assets/fonts/DejaVuSans-Bold.ttf';

  /// 中日韩字形：AOSP DroidSansFallback（不含 ASCII，只作 fallback）
  static const cjkAsset = 'assets/fonts/DroidSansFallback.ttf';

  static ByteData? _latinCache;
  static ByteData? _latinBoldCache;
  static ByteData? _cjkCache;

  /// [input]：docx/pptx/xlsx 文件字节；返回 PDF 字节。解析与绘制在独立 isolate 里跑，
  /// 避免大文件把 UI isolate 卡住。
  ///
  /// 图片策略（关键）：dart_pdf 只认 PNG / JPEG，EMF/WMF/TIFF/SVG 等塞进去会在
  /// `doc.save()` 时抛 "Unsupported image format"，整份文档就转不出来。所以先在
  /// 主 isolate 用引擎把其它格式转成 PNG，转不了的直接跳过，绝不让图片问题把
  /// 整份文档搞失败。
  static Future<Uint8List> convert(Uint8List input, OfficeKind kind, {void Function(String)? log}) async {
    final fonts = await _loadFonts();

    // ① 后台 isolate 解包，只挑出 dart_pdf 不认识的图片（纯 Dart，不碰 dart:ui）。
    final nonNative = await Isolate.run(() => _extractNonNativeMedia(input));

    // ② 主 isolate 用引擎解码转 PNG。必须在主 isolate：后台 isolate 里没有图片
    //    解码器注册表，调 instantiateImageCodec 会抛
    //    "Failed to access the internal image decoder registry"。
    final converted = <String, Uint8List>{};
    final skipped = <String>[];
    for (final entry in nonNative.entries) {
      final png = await _toPngBytes(entry.value);
      if (png != null) {
        converted[entry.key] = png;
      } else {
        skipped.add(entry.key);
      }
    }
    if (converted.isNotEmpty) {
      log?.call('已把 ${converted.length} 张非常规图片转成 PNG');
    }
    if (skipped.isNotEmpty) {
      log?.call('有 ${skipped.length} 张图片格式不受支持，已自动跳过（EMF/WMF/SVG 等）');
    }

    // ③ 排版 + 保存仍在后台 isolate 跑，带进去的只有转码好的 PNG。
    final result = await Isolate.run(() => _renderAll(input, fonts, kind, converted));
    for (final message in result.logs) {
      log?.call(message);
    }
    return result.bytes;
  }

  /// 解包并取出 dart_pdf 认不出的图片字节（PNG/JPEG 不取，渲染时直接从包里读，
  /// 免得 25MB 的课件把整包 media 都搬进内存）。
  static Map<String, Uint8List> _extractNonNativeMedia(Uint8List input) {
    final archive = _decodeArchive(input);
    final out = <String, Uint8List>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = file.name;
      if (!name.contains('/media/') || name.endsWith('/')) continue;
      Uint8List raw;
      try {
        raw = Uint8List.fromList(file.content as List<int>);
      } catch (_) {
        continue; // 解压失败就当没有这张图，别影响整份文档
      }
      if (raw.isEmpty || _isPngOrJpeg(raw)) continue;
      out[name] = raw;
    }
    return out;
  }

  /// 用 Flutter 引擎（dart:ui）把一张图片转成 PNG；解不了返回 null。
  static Future<Uint8List?> _toPngBytes(Uint8List raw) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      // 超大图先按宽度降采样再解码，避免一张未压缩 BMP 把内存顶爆。
      final targetWidth = raw.length > 4 * 1024 * 1024 ? 2048 : null;
      codec = await ui.instantiateImageCodec(raw, targetWidth: targetWidth);
      final frame = await codec.getNextFrame();
      image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      // 转码结果离谱大（>20MB）宁可跳过，别把 PDF 撑爆。
      if (bytes.length > 20 * 1024 * 1024) return null;
      return bytes;
    } catch (_) {
      // 引擎也不支持的格式（EMF/WMF/SVG 等）：跳过这张图，不影响其它内容。
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// save() 的异常是不是"图片格式不支持"这一类（不同 dart_pdf 版本措辞不同）。
  static bool _looksLikeImageFailure(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('image error') ||
        s.contains('unsupported image') ||
        s.contains('image format') ||
        s.contains('unable to guess the image type') ||
        s.contains('unable to decode') ||
        s.contains('unable decode') ||
        s.contains('decode the image') ||
        s.contains('invalid image') ||
        s.contains('invalid png') ||
        s.contains('invalid jpeg') ||
        s.contains('图片');
  }

  static Future<Uint8List> convertFile(String inputPath, String outputPath, OfficeKind kind,
      {void Function(String)? log}) async {
    final input = await File(inputPath).readAsBytes();
    final out = await convert(input, kind, log: log);
    await File(outputPath).writeAsBytes(out, flush: true);
    return out;
  }

  /// 解 ZIP 包；先认文件头，把"旧版二进制 Office"和"文件损坏"区分开，
  /// 只抛一句用户看得懂的话。
  static Archive _decodeArchive(Uint8List input) {
    const oleMagic = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
    final isOle = input.length >= oleMagic.length &&
        Iterable<int>.generate(oleMagic.length).every((i) => input[i] == oleMagic[i]);
    if (isOle) {
      throw Exception('这是旧版 Office 二进制格式（.doc/.xls/.ppt）。请用 Office 或 WPS 打开后'
          '“另存为” .docx / .xlsx / .pptx，再回来转换。');
    }
    final isZip = input.length >= 2 && input[0] == 0x50 && input[1] == 0x4B;
    if (!isZip) {
      throw Exception('文件内容不是有效的 .docx/.xlsx/.pptx（可能已损坏或后缀名不对）。');
    }
    try {
      return ZipDecoder().decodeBytes(input, verify: false);
    } catch (_) {
      throw Exception('文档包已损坏，无法解压。请用 Office/WPS 另存一份再试。');
    }
  }

  static Future<_OfficeFonts> _loadFonts() async {    _latinCache ??= await rootBundle.load(latinAsset);
    _latinBoldCache ??= await rootBundle.load(latinBoldAsset);
    _cjkCache ??= await rootBundle.load(cjkAsset);
    return _OfficeFonts(
      _toBytes(_latinCache!),
      _toBytes(_latinBoldCache!),
      _toBytes(_cjkCache!),
    );
  }

  static Uint8List _toBytes(ByteData d) => Uint8List.sublistView(
        d.buffer.asUint8List(),
        d.offsetInBytes,
        d.offsetInBytes + d.lengthInBytes,
      );

  /// 在后台 isolate 里排版并保存 PDF。
  ///
  /// [converted]：主 isolate 转好的 PNG（包内路径 -> PNG 字节）。渲染器取图统一
  /// 走 [_MediaImages]：转码结果优先，其次包内原始 PNG/JPEG，其它一律当没有。
  static Future<({Uint8List bytes, List<String> logs})> _renderAll(
      Uint8List input, _OfficeFonts fonts, OfficeKind kind, Map<String, Uint8List> converted) async {
    final logs = <String>[];
    final archive = _decodeArchive(input);
    final media = _MediaImages(archive, converted);

    // 每次重试都要从零排版：pw.Document 保存过一次就不能再 save。
    pw.Document build() {
      _pageCount = 0;
      // 内置 base14（Helvetica 等）不嵌入文件，pdf_oxide 渲染时找不到对应字体，
      // 西文会画成实心方块；所以西文也用嵌入 TTF，缺字形时再回退到 CJK 字体。
      final latin = pw.Font.ttf(ByteData.sublistView(fonts.latin));
      final latinBold = pw.Font.ttf(ByteData.sublistView(fonts.latinBold));
      final cjk = pw.Font.ttf(ByteData.sublistView(fonts.cjk));
      final theme = pw.ThemeData.withFont(
        base: latin,
        bold: latinBold,
        italic: latin,
        boldItalic: latinBold,
        fontFallback: [cjk],
      );
      final doc = pw.Document(theme: theme, title: 'Dimini');
      switch (kind) {
        case OfficeKind.docx:
          _DocxRenderer(archive, doc, media).render();
          break;
        case OfficeKind.pptx:
          _PptxRenderer(archive, doc, media).render();
          break;
        case OfficeKind.xlsx:
          _XlsxRenderer(archive, doc).render();
          break;
      }
      if (_pageCount == 0) {
        doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, build: (_) => pw.Center(child: pw.Text('（空文档）'))));
      }
      return doc;
    }

    // dart_pdf 要到 save() 才真正编码图片，走到这里还可能"图片不支持"：
    // 第一次按完整图片排版；失败就把转码图片剔掉重试；再失败就把所有图片都拿掉，
    // 保证正文一定能转出来，绝不把英文异常抛给用户。
    Uint8List? bytes;
    try {
      bytes = await build().save();
    } catch (e) {
      if (!_looksLikeImageFailure(e)) rethrow;
      logs.add('PDF 生成时遇到不支持的图片，已自动跳过并重新生成');
    }
    if (bytes != null) return (bytes: bytes, logs: logs);

    if (media.converted.isNotEmpty) {
      media.disabled.addAll(media.converted.keys);
      try {
        return (bytes: await build().save(), logs: logs);
      } catch (e) {
        if (!_looksLikeImageFailure(e)) rethrow;
        logs.add('转码后的图片仍有无法写入的，去掉全部图片再试一次');
      }
    }

    media.skipAll = true;
    try {
      return (bytes: await build().save(), logs: logs);
    } catch (_) {
      // 正文本身也排不出来（与图片无关），给一句中文说明，不把英文栈抛给用户。
      throw Exception('转换失败：文档内容无法排版成 PDF，请用 Office 或 WPS 另存一份再试。');
    }
  }
}

// ---------------------------------------------------------------------------
// 图片格式兼容（dart_pdf 只认 PNG / JPEG）
// ---------------------------------------------------------------------------

/// 读 ZIP 包里的某个文件；不存在或解压失败都返回 null（图片问题不让整份文档失败）。
Uint8List? _readPart(Archive archive, String path) {
  final f = archive.findFile(path);
  if (f == null) return null;
  try {
    return Uint8List.fromList(f.content as List<int>);
  } catch (_) {
    return null;
  }
}

/// 只认 PNG / JPEG 的文件头：dart_pdf 也只认这两种，别的格式要在别处转码。
bool _isPngOrJpeg(Uint8List b) {
  if (b.length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return true;
  return b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
}

/// 给 dart_pdf 建图片对象；不是 PNG/JPEG 的返回 null，由调用方跳过该图。
///
/// [path] 用来标明是包里哪个 media 文件（日志/排查时能对上号）。
pw.MemoryImage? _imageProviderOf(String path, Uint8List bytes) {
  if (bytes.isEmpty) return null;
  if (!_isPngOrJpeg(bytes)) return null;
  try {
    return pw.MemoryImage(bytes);
  } catch (_) {
    // 文件头像 PNG/JPEG 但内容坏了（截断/伪造）：跳过这张图，别让整份文档失败。
    return null;
  }
}

/// 渲染阶段唯一的图片来源。
///
/// 转码后的 PNG 优先，其次包内原始 PNG/JPEG；其余（EMF/WMF/SVG、转码失败的图）
/// 一律当没有。保存失败后的重试也靠它把坏图一个个摘掉。
class _MediaImages {
  _MediaImages(this.archive, this.converted);

  final Archive archive;

  /// 包内路径 -> 主 isolate 转好的 PNG 字节
  final Map<String, Uint8List> converted;

  /// 本轮要跳过的图片（save 报图片错后把转码图剔掉再试）
  final Set<String> disabled = {};

  /// true 表示这次排版所有图片都不放（最后的兜底重试）
  bool skipAll = false;

  Uint8List? bytesOf(String path) {
    if (skipAll || disabled.contains(path)) return null;
    final png = converted[path];
    if (png != null) return png;
    final raw = _readPart(archive, path);
    if (raw == null || raw.isEmpty) return null;
    return _isPngOrJpeg(raw) ? raw : null;
  }
}

// ---------------------------------------------------------------------------
// XML 小工具（不依赖前缀，兼容 w:/p:/a: 各种命名空间写法）
// ---------------------------------------------------------------------------

Iterable<XmlElement> _children(XmlElement e, String local) =>
    e.childElements.where((c) => c.name.local == local);

XmlElement? _child(XmlElement? e, String local) {
  if (e == null) return null;
  for (final c in e.childElements) {
    if (c.name.local == local) return c;
  }
  return null;
}

/// 按 local name 取所有后代元素。
///
/// `package:xml` 的 findAllElements 按带前缀的 qualified name 比对，OOXML 里
/// `a:tbl` / `a:blip` 这类带前缀元素用 'tbl' / 'blip' 是匹配不上的，统一走 local name。
Iterable<XmlElement> _desc(XmlElement e, String local) =>
    e.descendantElements.where((c) => c.name.local == local);

XmlElement? _firstDesc(XmlElement e, String local) {
  for (final c in e.descendantElements) {
    if (c.name.local == local) return c;
  }
  return null;
}

XmlElement? _path(XmlElement? e, List<String> locals) {
  var cur = e;
  for (final l in locals) {
    cur = _child(cur, l);
    if (cur == null) return null;
  }
  return cur;
}

String? _attr(XmlElement? e, String local) {
  if (e == null) return null;
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

double? _attrNum(XmlElement? e, String local) {
  final v = _attr(e, local);
  if (v == null) return null;
  return double.tryParse(v.trim());
}



double _twip(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0) / 20.0;
double _emu(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0) / 12700.0;

PdfColor? _hexColor(String? hex) {
  if (hex == null) return null;
  var h = hex.trim().replaceAll('#', '').toUpperCase();
  if (h.length == 8) h = h.substring(2); // AARRGGBB -> RRGGBB
  if (h.length == 6) {
    final v = int.tryParse(h, radix: 16);
    if (v != null) return PdfColor.fromInt(0xFF000000 | v);
  }
  if (h.length == 3) {
    final v = int.tryParse(h, radix: 16);
    if (v != null) {
      final r = (v >> 8) & 0xF, g = (v >> 4) & 0xF, b = v & 0xF;
      return PdfColor.fromInt(0xFF000000 | (r * 0x11) << 16 | (g * 0x11) << 8 | (b * 0x11));
    }
  }
  return null;
}

pw.Alignment _alignmentOf(String? value) {
  switch ((value ?? '').toLowerCase()) {
    case 'center':
      return pw.Alignment.center;
    case 'right':
    case 'end':
      return pw.Alignment.centerRight;
    case 'both':
    case 'justify':
      return pw.Alignment.centerLeft;
    default:
      return pw.Alignment.centerLeft;
  }
}

// ---------------------------------------------------------------------------
// DOCX
// ---------------------------------------------------------------------------

/// Word 样式里真正影响排版的少量属性。标题字号、段距、对齐大多只写在
/// `word/styles.xml`（如 Heading1），段落/run 上没有直接属性，必须解析样式链。
class _DocStyle {
  const _DocStyle({this.size, this.bold, this.before, this.after, this.line, this.align, this.basedOn});

  final double? size;
  final bool? bold;
  final double? before;
  final double? after;
  final double? line;
  final String? align;
  final String? basedOn;

  /// 自身属性优先，缺的从 basedOn 基样式继承。
  _DocStyle mergedWith(_DocStyle? base) {
    if (base == null) return this;
    return _DocStyle(
      size: size ?? base.size,
      bold: bold ?? base.bold,
      before: before ?? base.before,
      after: after ?? base.after,
      line: line ?? base.line,
      align: align ?? base.align,
      basedOn: basedOn,
    );
  }
}

class _DocxRenderer {
  _DocxRenderer(this.archive, this.doc, this.media);

  final Archive archive;
  final pw.Document doc;

  /// 图片统一从这里取（已转码/已过滤，见 [_MediaImages]）
  final _MediaImages media;

  late Uint8List _documentBytes;
  final Map<String, Uint8List> _images = {}; // 关系目标 -> 字节
  final Map<String, _DocStyle> _styles = {}; // styleId -> 解析后的样式
  double _pageW = 595.28, _pageH = 841.89;
  double _marginTop = 72, _marginRight = 72, _marginBottom = 72, _marginLeft = 72;
  double _defaultSize = 10.5;

  void render() {
    final file = archive.findFile('word/document.xml');
    if (file == null) return;
    _documentBytes = Uint8List.fromList(file.content as List<int>);
    _loadMedia();
    final xml = XmlDocument.parse(utf8.decode(_documentBytes, allowMalformed: true));
    final body = _child(xml.rootElement, 'body');
    if (body == null) return;
    _readPageSetup(body);
    final blocks = _buildBlocks(body);
    final format = PdfPageFormat(_pageW, _pageH,
        marginTop: _marginTop, marginBottom: _marginBottom, marginLeft: _marginLeft, marginRight: _marginRight);
    doc.addPage(pw.MultiPage(
      pageFormat: format,
      theme: doc.theme,
      build: (_) => blocks,
      footer: (_) => pw.SizedBox(),
    ));
    OfficePdf._pageCount++;
  }

  void _loadMedia() {
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = file.name;
      if (!name.startsWith('word/media/') || name.endsWith('/')) continue;
      // 只收 PNG/JPEG 和主 isolate 转码好的图；其它格式在预处理阶段已被跳过。
      final bytes = media.bytesOf(name);
      if (bytes != null) _images[name] = bytes;
    }
  }

  void _readPageSetup(XmlElement body) {
    XmlElement? sect;
    for (final child in body.childElements) {
      if (child.name.local == 'sectPr') sect = child;
      if (child.name.local == 'p') {
        final pSect = _path(child, ['pPr', 'sectPr']);
        if (pSect != null) sect = pSect;
      }
    }
    final pgSz = _child(sect, 'pgSz');
    final w = _attrNum(pgSz, 'w'), h = _attrNum(pgSz, 'h');
    if (w != null && w > 0) _pageW = w / 20;
    if (h != null && h > 0) _pageH = h / 20;
    final mar = _child(sect, 'pgMar');
    if (mar != null) {
      _marginTop = _twip(_attrNum(mar, 'top'));
      _marginRight = _twip(_attrNum(mar, 'right'));
      _marginBottom = _twip(_attrNum(mar, 'bottom'));
      _marginLeft = _twip(_attrNum(mar, 'left'));
    }
    final styles = archive.findFile('word/styles.xml');
    if (styles != null) {
      final sx = XmlDocument.parse(utf8.decode(styles.content as List<int>, allowMalformed: true));
      final docDefaults = _path(sx.rootElement, ['docDefaults', 'rPrDefault', 'rPr', 'sz']);
      final sz = _attrNum(docDefaults, 'val');
      if (sz != null && sz > 0) _defaultSize = sz / 2;
      _readStyles(sx.rootElement);
    }
  }

  void _readStyles(XmlElement root) {
    for (final s in _desc(root, 'style')) {
      final id = _attr(s, 'styleId');
      if (id == null) continue;
      final rPr = _child(s, 'rPr');
      final pPr = _child(s, 'pPr');
      final sp = _child(pPr, 'spacing');
      final szRaw = _attrNum(_child(rPr, 'sz'), 'val');
      final beforeRaw = _attrNum(sp, 'before');
      final afterRaw = _attrNum(sp, 'after');
      final lineRaw = _attrNum(sp, 'line');
      final b = _child(rPr, 'b');
      _styles[id] = _DocStyle(
        size: szRaw != null && szRaw > 0 ? szRaw / 2 : null,
        bold: b == null ? null : (_attr(b, 'val') ?? '1') != '0',
        before: beforeRaw == null ? null : _twip(beforeRaw),
        after: afterRaw == null ? null : _twip(afterRaw),
        line: lineRaw == null ? null : (lineRaw / 240.0).clamp(0.8, 3.0).toDouble(),
        align: _attr(_child(pPr, 'jc'), 'val'),
        basedOn: _attr(_child(s, 'basedOn'), 'val'),
      );
    }
    // 一次性把 basedOn 链压平，避免每次排版重复查找。
    for (final id in _styles.keys.toList()) {
      var merged = _styles[id]!;
      var baseId = merged.basedOn;
      var hops = 0;
      while (baseId != null && hops++ < 8) {
        final base = _styles[baseId];
        if (base == null) break;
        merged = merged.mergedWith(base);
        baseId = base.basedOn;
      }
      _styles[id] = merged;
    }
  }

  _DocStyle? _styleOf(String? styleId) => styleId == null ? null : _styles[styleId];

  List<pw.Widget> _buildBlocks(XmlElement body) {
    final blocks = <pw.Widget>[];
    for (final child in body.childElements) {
      switch (child.name.local) {
        case 'p':
          blocks.addAll(_paragraphBlocks(child));
          break;
        case 'tbl':
          final t = _table(child);
          if (t != null) blocks.add(t);
          break;
        case 'sdt':
          final content = _child(child, 'sdtContent');
          if (content != null) blocks.addAll(_buildBlocks(content));
          break;
      }
    }
    return blocks;
  }

  List<pw.Widget> _paragraphBlocks(XmlElement p) {
    final out = <pw.Widget>[];
    final pPr = _child(p, 'pPr');
    final style = _styleOf(_attr(_child(pPr, 'pStyle'), 'val'));
    final jc = _attr(_child(pPr, 'jc'), 'val') ?? style?.align;
    final spacing = _child(pPr, 'spacing');
    final beforeRaw = _attrNum(spacing, 'before');
    final afterRaw = _attrNum(spacing, 'after');
    final before = beforeRaw != null ? _twip(beforeRaw) : (style?.before ?? 0);
    final after = afterRaw != null ? _twip(afterRaw) : (style?.after ?? 0);
    final lineRaw = _attrNum(spacing, 'line');
    final lineSpacing = lineRaw != null
        ? (lineRaw / 240.0).clamp(0.8, 3.0).toDouble()
        : style?.line;
    final ind = _child(pPr, 'ind');
    final firstLine = _twip(_attrNum(ind, 'firstLine') ?? _attrNum(ind, 'hanging'));
    final isBullet = _path(pPr, ['numPr', 'ilvl']) != null || _path(pPr, ['numPr', 'numId']) != null;

    final spans = <pw.InlineSpan>[];
    final drawings = <({String path, Uint8List bytes})>[];
    for (final run in _children(p, 'r')) {
      final rPr = _child(run, 'rPr');
      final bEl = _child(rPr, 'b');
      final bold = bEl != null ? (_attr(bEl, 'val') ?? '1') != '0' : (style?.bold ?? false);
      final italic = _child(rPr, 'i') != null;
      final szRaw = _attrNum(_child(rPr, 'sz'), 'val');
      final size = szRaw != null && szRaw > 0 ? szRaw / 2 : (style?.size ?? _defaultSize);
      final color = _hexColor(_attr(_child(rPr, 'color'), 'val'));
      final underline = _child(rPr, 'u') != null;
      final buffer = StringBuffer();
      for (final node in run.childElements) {
        switch (node.name.local) {
          case 't':
            buffer.write(node.innerText);
            break;
          case 'tab':
            buffer.write('    ');
            break;
          case 'br':
          case 'cr':
            buffer.write('\n');
            break;
          case 'drawing':
          case 'pict':
            final part = _imagePartOf(node);
            if (part != null) drawings.add(part);
            break;
        }
      }
      final text = buffer.toString();
      if (text.isEmpty) continue;
      spans.add(pw.TextSpan(
        text: text,
        style: pw.TextStyle(
          fontSize: size,
          color: color ?? PdfColors.black,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontStyle: italic ? pw.FontStyle.italic : pw.FontStyle.normal,
          decoration: underline ? pw.TextDecoration.underline : null,
        ),
      ));
    }
    if (spans.isEmpty && drawings.isEmpty) {
      out.add(pw.SizedBox(height: math.max(after, 2)));
      return out;
    }
    final prefix = isBullet ? '•  ' : '';
    final rich = pw.RichText(
      textAlign: _alignmentOf(jc) == pw.Alignment.center
          ? pw.TextAlign.center
          : (_alignmentOf(jc) == pw.Alignment.centerRight ? pw.TextAlign.right : pw.TextAlign.left),
      text: pw.TextSpan(
        children: [
          if (prefix.isNotEmpty) pw.TextSpan(text: prefix, style: pw.TextStyle(fontSize: _defaultSize)),
          ...spans,
        ],
      ),
    );
    out.add(pw.Container(
      margin: pw.EdgeInsets.only(top: before, bottom: after == 0 ? 1.5 : after, left: firstLine > 0 ? firstLine : 0),
      alignment: _alignmentOf(jc),
      child: rich,
    ));
    if (lineSpacing != null && lineSpacing > 1.05) {
      // dart_pdf 的行距通过 TextStyle.height 控制，这里用空行近似
      out.add(pw.SizedBox(height: (_defaultSize * (lineSpacing - 1) * 1.2)));
    }
    for (final part in drawings) {
      out.add(_imageWidget(part));
    }
    return out;
  }

  /// 取段落里这张图的包内路径和可放进 PDF 的字节。
  ({String path, Uint8List bytes})? _imagePartOf(XmlElement node) {
    final blip = _firstDesc(node, 'blip');
    final id = _attr(blip, 'embed') ?? _attr(blip, 'link');
    if (id == null) return null;
    final path = _mediaTargetOf(id);
    if (path == null) return null;
    final bytes = _images[path];
    if (bytes == null) return null;
    return (path: path, bytes: bytes);
  }

  /// 通过 word/_rels/document.xml.rels 把 rId 映射成 word/media/xxx
  String? _mediaTargetOf(String rId) {
    final rels = archive.findFile('word/_rels/document.xml.rels');
    if (rels == null) return null;
    final xml = XmlDocument.parse(utf8.decode(rels.content as List<int>, allowMalformed: true));
    for (final rel in xml.rootElement.childElements) {
      if (_attr(rel, 'Id') == rId) {
        final target = _attr(rel, 'Target') ?? '';
        if (target.startsWith('media/')) return 'word/$target';
        if (target.startsWith('word/media/')) return target;
        return 'word/media/${target.split('/').last}';
      }
    }
    return null;
  }

  pw.Widget _imageWidget(({String path, Uint8List bytes}) part, {double? maxWidth}) {
    final image = _imageProviderOf(part.path, part.bytes);
    if (image == null) return pw.SizedBox(); // 格式不支持：跳过这张图，不打断排版
    return pw.Container(
      alignment: pw.Alignment.center,
      margin: const pw.EdgeInsets.only(top: 2, bottom: 6),
      child: pw.Image(image, fit: pw.BoxFit.contain, width: maxWidth, height: maxWidth == null ? null : maxWidth * 3),
    );
  }

  pw.Widget? _table(XmlElement tbl) {
    final grid = _child(tbl, 'tblGrid');
    final widths = <double>[];
    if (grid != null) {
      for (final col in _children(grid, 'gridCol')) {
        widths.add(_twip(_attrNum(col, 'w')));
      }
    }
    final rows = <pw.TableRow>[];
    for (final tr in _children(tbl, 'tr')) {
      final cells = <pw.Widget>[];
      for (final tc in _children(tr, 'tc')) {
        final children = <pw.Widget>[];
        for (final child in tc.childElements) {
          if (child.name.local == 'p') children.addAll(_paragraphBlocks(child));
          if (child.name.local == 'tbl') {
            final nested = _table(child);
            if (nested != null) children.add(nested);
          }
        }
        final shd = _hexColor(_attr(_path(tc, ['tcPr', 'shd']), 'fill'));
        cells.add(pw.Container(
          decoration: pw.BoxDecoration(color: shd),
          padding: const pw.EdgeInsets.all(3),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: children),
        ));
      }
      rows.add(pw.TableRow(children: cells));
    }
    if (rows.isEmpty) return null;
    final total = widths.fold<double>(0, (a, b) => a + b);
    final available = _pageW - _marginLeft - _marginRight;
    final columnWidths = <int, pw.TableColumnWidth>{};
    if (widths.isNotEmpty && total > 0) {
      final scale = total > available ? available / total : 1.0;
      for (var i = 0; i < widths.length; i++) {
        columnWidths[i] = pw.FixedColumnWidth(widths[i] * scale);
      }
    }
    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 2, bottom: 4),
      child: pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.5),
        columnWidths: columnWidths.isEmpty ? null : columnWidths,
        children: rows,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// PPTX
// ---------------------------------------------------------------------------

/// 一个占位符（placeholder）的几何与层级信息，用来给没有自带 xfrm 的
/// 幻灯片形状补位置——PowerPoint 里标题/正文框的位置和字号多数继承自
/// layout / master，只有真正拖过的形状才写 `p:spPr/a:xfrm`。
/// 坐标映射：pt = tx + 原始单位 * s。
///
/// 顶层形状的坐标单位是 EMU（1pt = 12700 EMU），所以 identity 的 s 是 1/12700；
/// 组内形状用的是组自己的子坐标单位（由 :chOff/:chExt 定义），进组时
/// 按 :ext / a:chExt 换算出新的比例，不能直接把子坐标当 EMU 用。
class _Xf {
  final double tx, ty, sx, sy;
  const _Xf(this.tx, this.ty, this.sx, this.sy);

  static const identity = _Xf(0, 0, 1 / 12700, 1 / 12700);

  _PhBox box(_PhBox b) => _PhBox(tx + b.x * sx, ty + b.y * sy, b.w * sx, b.h * sy);
}

class _PhBox {
  final double x, y, w, h;
  const _PhBox(this.x, this.y, this.w, this.h);
}

class _PhKey {
  final String? type;
  final int? idx;
  const _PhKey(this.type, this.idx);
  @override
  bool operator ==(Object o) => o is _PhKey && o.type == type && o.idx == idx;
  @override
  int get hashCode => Object.hash(type, idx);
  String get label => '$type:$idx';
}

class _PhSet {
  final Map<_PhKey, _PhBox> boxes = {};
  final Map<String, _PhBox> byLabel = {};

  void add(_PhKey k, _PhBox b) {
    boxes[k] = b;
    byLabel[k.label] = b;
  }

  _PhBox? find(_PhKey k) {
    final direct = boxes[k];
    if (direct != null) return direct;
    if (k.idx != null) {
      final byIdx = boxes[_PhKey(null, k.idx)];
      if (byIdx != null) return byIdx;
    }
    if (k.type != null) {
      for (final e in boxes.entries) {
        if (e.key.type == k.type) return e.value;
      }
    }
    return null;
  }
}

/// 某级段落（lvl1..lvl9）的默认字号/加粗/颜色/对齐，来自 lstStyle 或 txStyles。
class _LvlStyle {
  final double? size;
  final bool? bold;
  final PdfColor? color;
  final pw.TextAlign? align;
  final double? marL;
  const _LvlStyle({this.size, this.bold, this.color, this.align, this.marL});
}

class _PptxRenderer {
  _PptxRenderer(this.archive, this.doc, this.media);

  final Archive archive;
  final pw.Document doc;
  /// 图片统一从这里取（已转码/已过滤，见 [_MediaImages]）
  final _MediaImages media;
  double _slideW = 960, _slideH = 540;

  /// 主题色板：schemeClr 的 dk1/lt1/accent1… 到具体颜色的映射。
  final Map<String, PdfColor> _theme = {};

  /// 图片缓存：同一路径只建一个 ImageProvider（见 _imageOf）。
  final Map<String, pw.MemoryImage?> _imageCache = {};

  Uint8List _bytesOf(String name) {
    final f = archive.findFile(name);
    return f == null ? Uint8List(0) : Uint8List.fromList(f.content as List<int>);
  }

  XmlDocument? _xml(String name) {
    final bytes = _bytesOf(name);
    if (bytes.isEmpty) return null;
    try {
      return XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }

  // ── 关系与路径 ────────────────────────────────────────────────

  /// 取 `r:id`（关系 id）。`p:sldId` 上同时有 `id` 和 `r:id`，local 名相同，
  /// 只能靠命名空间前缀区分。
  String? _relIdOf(XmlElement e) {
    for (final a in e.attributes) {
      if (a.name.local == 'id' && (a.name.prefix == 'r' || a.name.prefix == 'relationships')) {
        return a.value;
      }
    }
    return null;
  }

  Map<String, String> _relsOf(String path) {
    final xml = _xml(path);
    final map = <String, String>{};
    if (xml == null) return map;
    for (final rel in xml.rootElement.childElements) {
      final id = _attr(rel, 'Id'), target = _attr(rel, 'Target');
      if (id != null && target != null) map[id] = target;
    }
    return map;
  }

  /// 把 rels 里的 Target 解析成 package 内路径（`../slideLayouts/x.xml` 等）。
  String _resolve(String basePart, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final parts = basePart.split('/');
    parts.removeLast(); // 去掉文件名
    for (final seg in target.split('/')) {
      if (seg == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (seg != '.') {
        parts.add(seg);
      }
    }
    return parts.join('/');
  }

  String? _relOfType(String partName, String typeSuffix) {
    final rels = _relsOf(_relsPathOf(partName));
    for (final rel in _relsOfXml(partName)) {
      final type = _attr(rel, 'Type') ?? '';
      if (!type.endsWith(typeSuffix)) continue;
      final id = _attr(rel, 'Id');
      final target = rels[id ?? ''];
      if (target != null) return _resolve(partName, target);
    }
    return null;
  }

  String _relsPathOf(String partName) {
    final i = partName.lastIndexOf('/');
    return '${partName.substring(0, i)}/_rels/${partName.substring(i + 1)}.rels';
  }

  Iterable<XmlElement> _relsOfXml(String partName) {
    final xml = _xml(_relsPathOf(partName));
    return xml == null ? const [] : xml.rootElement.childElements;
  }

  // ── 继承解析 ──────────────────────────────────────────────────

  _PhKey _phOf(XmlElement sp) {
    final ph = _path(sp, ['nvSpPr', 'nvPr', 'ph']) ?? _path(sp, ['nvPicPr', 'nvPr', 'ph']);
    if (ph == null) return const _PhKey(null, null);
    final type = _attr(ph, 'type');
    final idxRaw = _attr(ph, 'idx');
    return _PhKey(type, idxRaw == null ? null : int.tryParse(idxRaw));
  }

  _PhSet _collectPlaceholders(XmlDocument? xml) {
    final set = _PhSet();
    if (xml == null) return set;
    final tree = _child(_child(xml.rootElement, 'cSld'), 'spTree');
    if (tree == null) return set;
    for (final sp in tree.childElements) {
      if (sp.name.local != 'sp' && sp.name.local != 'pic') continue;
      final box = _boxOf(sp);
      if (box == null) continue;
      final key = _phOf(sp);
      if (key.type == null && key.idx == null) continue;
      set.add(key, box);
    }
    return set;
  }

  /// 形状自带的几何（pt）。没有 `p:spPr/a:xfrm` 时返回 null，交给占位符继承。
  /// 找不到任何几何信息时的兜底：宁可位置不准，也不能把文字丢掉。
  _PhBox _fallbackBox(_PhKey key, _PhSet layoutPh, _PhSet masterPh) {
    for (final set in [layoutPh, masterPh]) {
      final b = set.find(key);
      if (b != null) return b;
    }
    final isTitle = key.type == 'title' || key.type == 'ctrTitle';
    const m = 457200.0; // 0.5in
    final top = isTitle ? _slideH * 0.12 : _slideH * 0.06;
    final h = isTitle ? _slideH * 0.25 : _slideH * 0.84;
    final w = _slideW - m * 2;
    return _PhBox(m, top, w > 0 ? w : _slideW, h > 0 ? h : _slideH);
  }

  _PhBox? _boxOf(XmlElement sp) {
    final xfrm = _path(sp, ['spPr', 'xfrm']);
    final off = _child(xfrm, 'off');
    final ext = _child(xfrm, 'ext');
    if (off == null || ext == null) return null;
    final x = _attrNum(off, 'x') ?? 0, y = _attrNum(off, 'y') ?? 0;
    final w = _attrNum(ext, 'cx') ?? 0, h = _attrNum(ext, 'cy') ?? 0;
    if (w < 0 || h < 0) return null;
    return _PhBox(x, y, w, h);
  }

  /// master 的 `p:txStyles`：titleStyle / bodyStyle / otherStyle 的 lvl1..9。
  Map<String, Map<int, _LvlStyle>> _collectTxStyles(XmlDocument? master) {
    final out = <String, Map<int, _LvlStyle>>{};
    if (master == null) return out;
    final styles = _child(master.rootElement, 'txStyles');
    if (styles == null) return out;
    for (final style in styles.childElements) {
      final key = style.name.local; // titleStyle / bodyStyle / otherStyle
      final levels = <int, _LvlStyle>{};
      for (var lvl = 1; lvl <= 9; lvl++) {
        final lvlPr = _child(style, 'lvl${lvl}pPr');
        if (lvlPr == null) continue;
        levels[lvl - 1] = _lvlStyleOf(lvlPr);
      }
      out[key] = levels;
    }
    return out;
  }

  /// 占位符自身（layout / master 的 sp）上的 `a:lstStyle`，按层级取默认。
  Map<int, _LvlStyle> _collectListStyle(XmlDocument? xml, _PhKey key) {
    final out = <int, _LvlStyle>{};
    if (xml == null) return out;
    final tree = _child(_child(xml.rootElement, 'cSld'), 'spTree');
    if (tree == null) return out;
    for (final sp in tree.childElements) {
      if (sp.name.local != 'sp') continue;
      if (_phOf(sp) != key) continue;
      final txBody = _child(sp, 'txBody');
      final lst = txBody == null ? null : _child(txBody, 'lstStyle');
      if (lst == null) continue;
      for (var lvl = 1; lvl <= 9; lvl++) {
        final lvlPr = _child(lst, 'lvl${lvl}pPr');
        if (lvlPr == null) continue;
        out[lvl - 1] = _lvlStyleOf(lvlPr);
      }
      break;
    }
    return out;
  }

  _LvlStyle _lvlStyleOf(XmlElement lvlPr) {
    final defRPr = _child(lvlPr, 'defRPr');
    final sz = _attrNum(defRPr, 'sz');
    return _LvlStyle(
      size: sz != null && sz > 0 ? sz / 100 : null,
      bold: _attr(defRPr, 'b') == '1' ? true : null,
      color: _fillColor(defRPr),
      align: _alignOf(_attr(lvlPr, 'algn')),
      marL: _emu(_attrNum(lvlPr, 'marL')),
    );
  }

  pw.TextAlign? _alignOf(String? algn) => switch (algn) {
        'ctr' => pw.TextAlign.center,
        'r' => pw.TextAlign.right,
        'just' || 'justLow' => pw.TextAlign.justify,
        'l' => pw.TextAlign.left,
        _ => null,
      };

  // ── 渲染 ──────────────────────────────────────────────────────

  void render() {
    _loadTheme();
    final pres = _xml('ppt/presentation.xml');
    if (pres == null) return;
    final sldSz = _child(pres.rootElement, 'sldSz');
    final cx = _attrNum(sldSz, 'cx'), cy = _attrNum(sldSz, 'cy');
    if (cx != null && cx > 0) _slideW = _emu(cx);
    if (cy != null && cy > 0) _slideH = _emu(cy);
    final rels = _relsOf('ppt/_rels/presentation.xml.rels');
    final format = PdfPageFormat(_slideW, _slideH, marginAll: 0);
    final ids = <String>[];
    final sldIdLst = _child(pres.rootElement, 'sldIdLst');
    if (sldIdLst != null) {
      for (final id in _children(sldIdLst, 'sldId')) {
        final r = _relIdOf(id);
        if (r != null) ids.add(r);
      }
    }
    if (ids.isEmpty) {
      // 没有 rels 时按文件名顺序兜底
      final names = archive.files
          .where((f) => f.isFile && RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name))
          .map((f) => f.name)
          .toList()
        ..sort((a, b) {
          final na = int.tryParse(RegExp(r'(\d+)').firstMatch(a)!.group(1)!) ?? 0;
          final nb = int.tryParse(RegExp(r'(\d+)').firstMatch(b)!.group(1)!) ?? 0;
          return na.compareTo(nb);
        });
      for (final name in names) {
        doc.addPage(_slidePage(name, format));
        OfficePdf._pageCount++;
      }
      return;
    }
    var rendered = 0;
    for (final rid in ids) {
      final target = rels[rid];
      if (target == null) continue;
      final path = _resolve('ppt/presentation.xml', target);
      doc.addPage(_slidePage(path, format));
      OfficePdf._pageCount++;
      rendered++;
    }
    // rels 指向的页一个都没解析出来时，退回按文件名渲染，避免输出空白文档
    if (rendered == 0) {
      final names = archive.files
          .where((f) => f.isFile && RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name))
          .map((f) => f.name)
          .toList()
        ..sort((a, b) => a.compareTo(b));
      for (final name in names) {
        doc.addPage(_slidePage(name, format));
        OfficePdf._pageCount++;
      }
    }
  }

  pw.Page _slidePage(String slidePath, PdfPageFormat format) {
    final xml = _xml(slidePath);
    final layoutPath = _relOfType(slidePath, 'slideLayout');
    final layoutXml = layoutPath == null ? null : _xml(layoutPath);
    final masterPath = layoutPath == null ? null : _relOfType(layoutPath, 'slideMaster');
    final masterXml = masterPath == null ? null : _xml(masterPath);
    final layoutPh = _collectPlaceholders(layoutXml);
    final masterPh = _collectPlaceholders(masterXml);
    final txStyles = _collectTxStyles(masterXml);
    final rels = _relsOf(_relsPathOf(slidePath));

    return pw.Page(
      pageFormat: format,
      build: (ctx) {
        final children = <pw.Widget>[];
        if (xml == null) return pw.SizedBox();
        final cSld = _child(xml.rootElement, 'cSld');
        final bg = _hexColor(_attr(_path(cSld, ['bg', 'bgPr', 'solidFill', 'srgbClr']), 'val')) ??
            _hexColor(_attr(_path(cSld, ['bg', 'bgRef', 'srgbClr']), 'val'));
        if (bg != null) {
          children.add(pw.Positioned.fill(child: pw.Container(decoration: pw.BoxDecoration(color: bg))));
        }
        // master/layout 上的装饰性形状（页眉线、色块）也画出来
        _addBackgroundShapes(masterXml, masterPath, children);
        _addBackgroundShapes(layoutXml, layoutPath, children);
        final spTree = _child(cSld, 'spTree');
        if (spTree != null) {
          _addShapes(
            spTree,
            rels,
            children,
            xf: _Xf.identity,
            layoutPh: layoutPh,
            masterPh: masterPh,
            txStyles: txStyles,
            layoutXml: layoutXml,
            masterXml: masterXml,
          );
        }
        return pw.Stack(children: children);
      },
    );
  }

  /// master / layout 里没有占位符标记的形状 = 装饰元素，直接按坐标画。
  ///
  /// 除了纯色块，还要处理图片（封面整块背景图）、渐变填充和只有描边的形状——
  /// 否则封面会是白底黑字，和原稿的深色底白字差得很远。
  void _addBackgroundShapes(XmlDocument? xml, String? partName, List<pw.Widget> out) {
    if (xml == null || partName == null) return;
    final tree = _child(_child(xml.rootElement, 'cSld'), 'spTree');
    if (tree == null) return;
    final rels = _relsOf(_relsPathOf(partName));
    for (final sp in tree.childElements) {
      final local = sp.name.local;
      if (local == 'pic') {
        _addPicture(sp, rels, out, _Xf.identity, _PhSet(), _PhSet(), basePart: partName);
        continue;
      }
      if (local == 'cxnSp') {
        _addConnector(sp, out, _Xf.identity);
        continue;
      }
      if (local != 'sp') continue;
      final key = _phOf(sp);
      if (key.type != null || key.idx != null) continue;
      if (_isLineShape(sp)) {
        _addLine(sp, out, _Xf.identity);
        continue;
      }
      final own = _boxOf(sp);
      if (own == null) continue;
      final box = _Xf.identity.box(own);
      final gradient = _gradientOf(sp);
      final fill = _fillOf(sp);
      final line = _lineColorOf(sp);
      final shadow = _shadowOf(sp);
      if (fill == null && gradient == null && line == null) continue;
      out.add(pw.Positioned(
        left: box.x,
        top: box.y,
        child: pw.Container(
          width: box.w,
          height: box.h,
          decoration: pw.BoxDecoration(
            color: gradient == null ? fill : null,
            gradient: gradient,
            boxShadow: shadow == null ? null : [shadow],
            border: line == null ? null : pw.Border.all(color: line, width: _lineWidthOf(sp)),
            borderRadius: _radiusOf(sp, box),
          ),
        ),
      ));
    }
  }

  /// 渐变：按全部色标和角度生成 dart_pdf 的 [pw.LinearGradient]。
  ///
  /// 只取第一色标会让"深蓝到浅蓝"这类封面渐变变成一块死色，所以这里把
  /// `a:gsLst` 的所有色标都带上，`a:lin@ang`（1/60000 度）换算成方向。
  pw.LinearGradient? _gradientOf(XmlElement sp) {
    final grad = _child(_child(sp, 'spPr'), 'gradFill');
    if (grad == null) return null;
    final lst = _child(grad, 'gsLst');
    if (lst == null) return null;
    final colors = <PdfColor>[];
    final stops = <double>[];
    for (final gs in _children(lst, 'gs')) {
      final c = _colorOfNode(gs.childElements.isEmpty ? null : gs.childElements.first);
      if (c == null) continue;
      colors.add(c);
      stops.add((_attrNum(gs, 'pos') ?? 0) / 100000.0);
    }
    if (colors.isEmpty) return null;
    final angDeg = (_attrNum(_child(grad, 'lin'), 'ang') ?? 0) / 60000.0;
    final rad = angDeg * math.pi / 180.0;
    final dx = math.cos(rad) * 0.5;
    final dy = math.sin(rad) * 0.5;
    var ok = stops.length == colors.length;
    if (ok) {
      for (var i = 1; i < stops.length; i++) {
        if (stops[i] < stops[i - 1]) ok = false;
      }
    }
    return pw.LinearGradient(
      colors: colors,
      stops: ok && stops.last > stops.first ? stops : null,
      begin: pw.Alignment(-dx, -dy),
      end: pw.Alignment(dx, dy),
    );
  }

  /// 外部阴影：`a:effectLst/a:outerShdw` 的模糊半径、距离与方向换成 BoxShadow。
  pw.BoxShadow? _shadowOf(XmlElement sp) {
    final sh = _path(_child(sp, 'spPr'), ['effectLst', 'outerShdw']);
    if (sh == null) return null;
    final color = _colorOfNode(_child(sh, 'srgbClr') ?? _child(sh, 'schemeClr')) ?? PdfColors.black;
    final blur = _emu(_attrNum(sh, 'blurRad') ?? 0).clamp(0.0, 40.0);
    final dist = _emu(_attrNum(sh, 'dist') ?? 0).clamp(0.0, 40.0);
    final dirDeg = (_attrNum(sh, 'dir') ?? 0) / 60000.0;
    final rad = dirDeg * math.pi / 180.0;
    if (blur == 0 && dist == 0) return null;
    return pw.BoxShadow(
      color: color,
      blurRadius: blur,
      offset: PdfPoint(math.cos(rad) * dist, math.sin(rad) * dist),
    );
  }

  void _addShapes(
    XmlElement tree,
    Map<String, String> rels,
    List<pw.Widget> out, {
    required _Xf xf,
    required _PhSet layoutPh,
    required _PhSet masterPh,
    required Map<String, Map<int, _LvlStyle>> txStyles,
    required XmlDocument? layoutXml,
    required XmlDocument? masterXml,
  }) {
    for (final shape in tree.childElements) {
      switch (shape.name.local) {
        case 'sp':
          if (_isLineShape(shape)) {
            _addLine(shape, out, xf);
          } else {
            _addTextShape(shape, out, xf, layoutPh, masterPh, txStyles, layoutXml, masterXml);
          }
          break;
        case 'pic':
          _addPicture(shape, rels, out, xf, layoutPh, masterPh);
          break;
        case 'graphicFrame':
          _addFrame(shape, out, xf);
          break;
        case 'cxnSp':
          _addConnector(shape, out, xf);
          break;
        case 'grpSp':
          _addShapes(
            shape,
            rels,
            out,
            xf: _enterGroup(xf, shape),
            layoutPh: layoutPh,
            masterPh: masterPh,
            txStyles: txStyles,
            layoutXml: layoutXml,
            masterXml: masterXml,
          );
          break;
      }
    }
  }

  /// 进入组坐标系：子元素坐标先按 `a:chOff`/`a:chExt` 映射到组自身空间，
  /// 再乘上组相对父级的缩放。PowerPoint 的分组常把子形状放在另一套坐标里，
  /// 只取 `a:off` 会把整组图形挤到左上角并缩小。
  _Xf _enterGroup(_Xf parent, XmlElement grpSp) {
    final xfrm = _path(grpSp, ['grpSpPr', 'xfrm']);
    final off = _child(xfrm, 'off');
    final ext = _child(xfrm, 'ext');
    final chOff = _child(xfrm, 'chOff');
    final chExt = _child(xfrm, 'chExt');
    // 组自身的 off/ext 是 EMU；chOff/chExt 是子坐标单位，两者比值就是缩放。
    final gx = _attrNum(off, 'x') ?? 0, gy = _attrNum(off, 'y') ?? 0;
    final gw = _attrNum(ext, 'cx') ?? 0, gh = _attrNum(ext, 'cy') ?? 0;
    final cx = _attrNum(chOff, 'x') ?? 0, cy = _attrNum(chOff, 'y') ?? 0;
    final cw = _attrNum(chExt, 'cx') ?? 0, ch = _attrNum(chExt, 'cy') ?? 0;
    final rx = cw.abs() > 0.01 ? gw / cw : 1.0;
    final ry = ch.abs() > 0.01 ? gh / ch : 1.0;
    return _Xf(
      parent.tx + parent.sx * (gx - rx * cx),
      parent.ty + parent.sy * (gy - ry * cy),
      parent.sx * rx,
      parent.sy * ry,
    );
  }

  // ── 颜色 ─────────────────────────────────────────────────────

  void _loadTheme() {
    for (final f in archive.files) {
      if (!f.isFile) continue;
      if (!RegExp(r'^ppt/theme/theme\d+\.xml$').hasMatch(f.name)) continue;
      final xml = _xml(f.name);
      final scheme = xml == null ? null : _firstDesc(xml.rootElement, 'clrScheme');
      if (scheme == null) continue;
      for (final slot in scheme.childElements) {
        final c = _colorOfNode(slot.childElements.isEmpty ? null : slot.childElements.first);
        if (c != null) _theme[slot.name.local] = c;
      }
      if (_theme.isNotEmpty) return;
    }
  }

  /// 解析 a:srgbClr / a:schemeClr（含 lumMod/lumOff）/ a:sysClr。
  PdfColor? _colorOfNode(XmlElement? node) {
    if (node == null) return null;
    final local = node.name.local;
    if (local == 'srgbClr') return _hexColor(_attr(node, 'val'));
    if (local == 'sysClr') return _hexColor(_attr(node, 'lastClr') ?? '000000');
    if (local == 'schemeClr') {
      final base = _theme[_attr(node, 'val') ?? ''] ?? PdfColors.black;
      final mod = _attrNum(_child(node, 'lumMod'), 'val');
      final off = _attrNum(_child(node, 'lumOff'), 'val');
      if (mod == null && off == null) return base;
      final m = (mod ?? 100000) / 100000.0;
      final o = (off ?? 0) / 100000.0;
      double adj(double v) => (v * m + o).clamp(0.0, 1.0);
      return PdfColor(adj(base.red), adj(base.green), adj(base.blue));
    }
    return null;
  }

  /// a:solidFill 里的颜色（srgbClr / schemeClr / sysClr 都支持）。
  PdfColor? _fillColor(XmlElement? fillParent) {
    if (fillParent == null) return null;
    final fill = _child(fillParent, 'solidFill');
    if (fill == null || fill.childElements.isEmpty) return null;
    return _colorOfNode(fill.childElements.first);
  }

  bool _isLineShape(XmlElement sp) {
    final geom = _attr(_path(sp, ['spPr', 'prstGeom']), 'prst') ?? '';
    return geom == 'line' || geom.startsWith('straightConnector');
  }

  void _addLine(XmlElement sp, List<pw.Widget> out, _Xf xf) {
    final own = _boxOf(sp);
    if (own == null) return;
    final box = xf.box(own);
    final ln = _child(sp, 'ln');
    final color = _fillColor(ln) ?? _fillColor(_child(sp, 'spPr')) ?? PdfColors.grey700;
    final rawW = _emu(_attrNum(ln, 'w'));
    final width = (rawW <= 0 ? 1.0 : rawW).clamp(0.5, 6.0);
    final dx = box.w, dy = box.h;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 0.5) return;
    final angle = math.atan2(dy, dx);
    out.add(pw.Positioned(
      left: box.x,
      top: box.y,
      child: pw.Transform.rotate(
        angle: angle,
        alignment: pw.Alignment.centerLeft,
        child: pw.Container(width: len, height: width, color: color),
      ),
    ));
  }

  PdfColor? _fillOf(XmlElement sp) => _fillColor(_child(sp, 'spPr'));

  PdfColor? _lineColorOf(XmlElement sp) => _fillColor(_child(sp, 'ln'));

  double _lineWidthOf(XmlElement sp) {
    final w = _emu(_attrNum(_child(sp, 'ln'), 'w'));
    return w <= 0 ? 0.75 : w.clamp(0.25, 6.0);
  }

  pw.BorderRadius? _radiusOf(XmlElement sp, _PhBox box) {
    final geom = _attr(_path(sp, ['spPr', 'prstGeom']), 'prst');
    if (geom == 'roundRect' || geom == 'ellipse') {
      return pw.BorderRadius.circular(geom == 'ellipse' ? box.w / 2 : 6);
    }
    return null;
  }

  void _addConnector(XmlElement sp, List<pw.Widget> out, _Xf xf) {
    final own = _boxOf(sp);
    if (own == null) return;
    final box = xf.box(own);
    final color = _fillColor(_child(sp, 'ln')) ?? _fillOf(sp) ?? PdfColors.grey600;
    final width = _emu(_attrNum(_path(sp, ['spPr', 'ln']), 'w')).clamp(0.5, 8.0);
    out.add(pw.Positioned(
      left: box.x,
      top: box.y,
      child: pw.Container(
        width: box.w < 1 ? 1 : box.w,
        height: box.h < width ? width : box.h,
        color: color,
      ),
    ));
  }

  void _addTextShape(
    XmlElement sp,
    List<pw.Widget> out,
    _Xf xf,
    _PhSet layoutPh,
    _PhSet masterPh,
    Map<String, Map<int, _LvlStyle>> txStyles,
    XmlDocument? layoutXml,
    XmlDocument? masterXml,
  ) {
    final key = _phOf(sp);
    final raw = _boxOf(sp) ?? _fallbackBox(key, layoutPh, masterPh);
    final inherited = xf.box(raw);
    final x = inherited.x, y = inherited.y, w = inherited.w, h = inherited.h;
    // 文字字号与组缩放无关（PowerPoint 缩放组不改字号），这里恒定 1
    const fontScale = 1.0;

    final fill = _fillOf(sp);
    final txBody = _child(sp, 'txBody');
    final bodyPr = txBody == null ? null : _child(txBody, 'bodyPr');
    final anchor = (_attr(bodyPr, 'anchor') ?? 't').toLowerCase();
    // 占位符：layout/master 上同名占位符给的层级默认样式
    final layoutStyle = key.type == null && key.idx == null
        ? const <int, _LvlStyle>{}
        : _collectListStyle(layoutXml, key);
    final masterStyle = key.type == null && key.idx == null
        ? const <int, _LvlStyle>{}
        : _collectListStyle(masterXml, key);
    final styleKey = switch (key.type) {
      'ctrTitle' || 'title' => 'titleStyle',
      'subTitle' || 'body' || 'obj' => 'bodyStyle',
      _ => 'otherStyle',
    };
    final themeLevels = txStyles[styleKey] ?? const <int, _LvlStyle>{};

    final paragraphs = <pw.Widget>[];
    for (final p in txBody == null ? const <XmlElement>[] : _children(txBody, 'p')) {
      final pPr = _child(p, 'pPr');
      final lvlRaw = int.tryParse(_attr(pPr, 'lvl') ?? '0') ?? 0;
      final lvl = lvlRaw.clamp(0, 8);
      final defRPr = _child(pPr, 'defRPr');
      final paraSz = _attrNum(defRPr, 'sz');
      final paraBold = _attr(defRPr, 'b') == '1';
      final paraColor = _fillColor(defRPr);
      final lvlStyle = layoutStyle[lvl] ?? masterStyle[lvl] ?? themeLevels[lvl] ?? const _LvlStyle();
      final algn = _alignOf(_attr(pPr, 'algn')) ?? lvlStyle.align;
      final buf = <pw.InlineSpan>[];
      for (final r in _children(p, 'r')) {
        final t = _child(r, 't');
        final text = t?.innerText ?? '';
        if (text.isEmpty) continue;
        final rPr = _child(r, 'rPr');
        final sz = _attrNum(rPr, 'sz') ?? paraSz ?? (lvlStyle.size != null ? (lvlStyle.size! * 100).round() : null);
        final bFlag = _attr(rPr, 'b');
        final bold = bFlag == '1' || (bFlag == null && (paraBold || (lvlStyle.bold ?? false)));
        final color = _fillColor(rPr) ?? paraColor ?? lvlStyle.color;
        final pt = (sz != null && sz > 0 ? sz / 100 : 18) * fontScale;
        buf.add(pw.TextSpan(
          text: text,
          style: pw.TextStyle(
            fontSize: pt,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: color ?? PdfColors.black,
          ),
        ));
      }
      // a:fld（页码等）的文本在 a:t 里，和其它 run 一样兜底
      if (buf.isEmpty) {
        for (final fld in _desc(p, 'fld')) {
          final t = _child(fld, 't');
          final text = t?.innerText ?? '';
          if (text.isEmpty) continue;
          buf.add(pw.TextSpan(
            text: text,
            style: pw.TextStyle(
              fontSize: (lvlStyle.size ?? 18) * fontScale,
              color: lvlStyle.color ?? PdfColors.black,
            ),
          ));
        }
      }
      if (buf.isEmpty) continue;
      final spaceBefore = lvlStyle.marL;
      paragraphs.add(pw.Container(
        margin: pw.EdgeInsets.only(bottom: 2, left: spaceBefore != null ? 0 : 0),
        child: pw.RichText(
          textAlign: algn ?? pw.TextAlign.left,
          text: pw.TextSpan(children: buf),
        ),
      ));
    }

    if (paragraphs.isEmpty && fill == null) return;
    final align = anchor == 'ctr'
        ? pw.Alignment.center
        : (anchor == 'b' ? pw.Alignment.bottomLeft : pw.Alignment.topLeft);
    out.add(pw.Positioned(
      left: x,
      top: y,
      child: pw.ConstrainedBox(
        constraints: pw.BoxConstraints(
          maxWidth: w > 0 ? w : 500,
          minHeight: h > 0 ? h : 0,
          maxHeight: h > 0 ? h * 4 : double.infinity,
        ),
        child: pw.Container(
          alignment: align,
          decoration: (fill == null && _lineColorOf(sp) == null)
              ? null
              : pw.BoxDecoration(
                  color: fill,
                  borderRadius: _radiusOf(sp, inherited),
                  border: _lineColorOf(sp) == null
                      ? null
                      : pw.Border.all(
                          color: _lineColorOf(sp)!, width: _lineWidthOf(sp)),
                ),
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1),
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: paragraphs,
          ),
        ),
      ),
    ));
  }

  void _addPicture(
    XmlElement pic,
    Map<String, String> rels,
    List<pw.Widget> out,
    _Xf xf,
    _PhSet layoutPh,
    _PhSet masterPh, {
    String basePart = 'ppt/slides/slide1.xml',
  }) {
    final key = _phOf(pic);
    final raw = _boxOf(pic) ?? layoutPh.find(key) ?? masterPh.find(key);
    if (raw == null) return;
    final box = xf.box(raw);
    final blip = _firstDesc(pic, 'blip');
    final rid = _attr(blip, 'embed') ?? _attr(blip, 'link');
    if (rid == null) return;
    final target = rels[rid];
    if (target == null) return;
    final path = _resolve(basePart, target);
    final image = _imageOf(path);
    if (image == null) return;
    try {
      out.add(pw.Positioned(
        left: box.x,
        top: box.y,
        child: pw.Image(image,
            width: box.w, height: box.h, fit: pw.BoxFit.contain, alignment: pw.Alignment.center),
      ));
    } catch (_) {
      // 兜底：图片摆放异常时跳过这张图，别让整份文档失败
    }
  }

  /// 同一份图片只建一个 ImageProvider：dart_pdf 按 provider 实例做缓存，
  /// 否则每一页都会把整张背景图重新塞进 PDF（113 页的课件能膨胀到 160MB）。
  ///
  /// 图片格式在这里兜底：_MediaImages 只给 PNG/JPEG（转码好的或原生的），
  /// 不支持格式已经过滤掉，不会走到 dart_pdf 里再抛 "Unsupported image format"。
  pw.MemoryImage? _imageOf(String path) {
    if (_imageCache.containsKey(path)) return _imageCache[path];
    final bytes = media.bytesOf(path);
    final image = bytes == null ? null : _imageProviderOf(path, bytes);
    _imageCache[path] = image;
    return image;
  }

  void _addFrame(XmlElement frame, List<pw.Widget> out, _Xf xf) {
    final xfrm = _path(frame, ['xfrm']);
    final off = _child(xfrm, 'off');
    final ext = _child(xfrm, 'ext');
    final rawBox = _PhBox(
      _attrNum(off, 'x') ?? 0,
      _attrNum(off, 'y') ?? 0,
      _attrNum(ext, 'cx') ?? 0,
      _attrNum(ext, 'cy') ?? 0,
    );
    final x = xf.box(rawBox).x;
    final y = xf.box(rawBox).y;
    final w = xf.box(rawBox).w;
    final tbl = _firstDesc(frame, 'tbl');
    if (tbl == null) return;
    const fontScale = 1.0;
    // 列宽来自 a:tblGrid/a:gridCol@w，缺失时均分
    final grid = _child(tbl, 'tblGrid');
    final colWs = <double>[];
    if (grid != null) {
      for (final col in _children(grid, 'gridCol')) {
        final cw = (_attrNum(col, 'w') ?? 0) * xf.sx;
        if (cw > 0) colWs.add(cw);
      }
    }
    Map<int, pw.TableColumnWidth>? widths;
    if (colWs.isNotEmpty) {
      widths = {for (var i = 0; i < colWs.length; i++) i: pw.FixedColumnWidth(colWs[i])};
    }
    final rows = <pw.TableRow>[];
    for (final tr in _children(tbl, 'tr')) {
      final cells = <pw.Widget>[];
      for (final tc in _children(tr, 'tc')) {
        final cellFill = _hexColor(_attr(_path(tc, ['tcPr', 'solidFill', 'srgbClr']), 'val'));
        final texts = <pw.Widget>[];
        for (final p in _desc(tc, 'p')) {
          final runs = <pw.InlineSpan>[];
          for (final r in _desc(p, 'r')) {
            final t = _child(r, 't');
            final text = t?.innerText ?? '';
            if (text.isEmpty) continue;
            final rPr = _child(r, 'rPr');
            final sz = _attrNum(rPr, 'sz');
            runs.add(pw.TextSpan(
              text: text,
              style: pw.TextStyle(
                fontSize: (sz != null && sz > 0 ? sz / 100 : 12) * fontScale,
                fontWeight: _attr(rPr, 'b') == '1' ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: _hexColor(_attr(_path(rPr, ['solidFill', 'srgbClr']), 'val')) ?? PdfColors.black,
              ),
            ));
          }
          if (runs.isEmpty) {
            final s = _desc(p, 't').map((t) => t.innerText).join();
            if (s.isEmpty) continue;
            runs.add(pw.TextSpan(text: s, style: pw.TextStyle(fontSize: 12 * fontScale)));
          }
          texts.add(pw.RichText(text: pw.TextSpan(children: runs)));
        }
        cells.add(pw.Container(
          padding: const pw.EdgeInsets.all(3),
          decoration: cellFill == null ? null : pw.BoxDecoration(color: cellFill),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: texts),
        ));
      }
      rows.add(pw.TableRow(children: cells));
    }
    if (rows.isEmpty) return;
    out.add(pw.Positioned(
      left: x,
      top: y,
      child: pw.Container(
        width: w > 0 ? w : null,
        child: pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
          columnWidths: widths,
          children: rows,
        ),
      ),
    ));
  }
}

// ---------------------------------------------------------------------------
// XLSX
// ---------------------------------------------------------------------------

class _XlsxRenderer {
  _XlsxRenderer(this.archive, this.doc);

  final Archive archive;
  final pw.Document doc;

  XmlDocument? _xml(String name) {
    final f = archive.findFile(name);
    if (f == null) return null;
    try {
      return XmlDocument.parse(utf8.decode(f.content as List<int>, allowMalformed: true));
    } catch (_) {
      return null;
    }
  }

  List<String> _sharedStrings() {
    final xml = _xml('xl/sharedStrings.xml');
    final out = <String>[];
    if (xml == null) return out;
    for (final si in _children(xml.rootElement, 'si')) {
      out.add(_desc(si, 't').map((t) => t.innerText).join());
    }
    return out;
  }

  void render() {
    final wb = _xml('xl/workbook.xml');
    if (wb == null) return;
    final shared = _sharedStrings();
    final relsXml = _xml('xl/_rels/workbook.xml.rels');
    final rels = <String, String>{};
    if (relsXml != null) {
      for (final rel in relsXml.rootElement.childElements) {
        final id = _attr(rel, 'Id'), target = _attr(rel, 'Target');
        if (id != null && target != null) rels[id] = target;
      }
    }
    final sheets = <String>[];
    final sheetEl = _child(wb.rootElement, 'sheets');
    if (sheetEl != null) {
      for (final s in _children(sheetEl, 'sheet')) {
        var rid = '';
        for (final a in s.attributes) {
          if (a.name.local == 'id') rid = a.value;
        }
        final target = rels[rid];
        final name = target == null
            ? 'xl/worksheets/sheet${sheets.length + 1}.xml'
            : (target.startsWith('/') ? target.substring(1) : 'xl/$target').replaceAll('xl//', 'xl/');
        sheets.add(name);
      }
    }
    if (sheets.isEmpty) {
      sheets.add('xl/worksheets/sheet1.xml');
    }
    for (var i = 0; i < sheets.length; i++) {
      _renderSheet(sheets[i], shared, i + 1);
    }
  }

  int _colIndex(String ref) {
    var n = 0;
    for (final ch in ref.codeUnits) {
      if (ch >= 65 && ch <= 90) {
        n = n * 26 + (ch - 64);
      } else {
        break;
      }
    }
    return n - 1;
  }

  void _renderSheet(String path, List<String> shared, int index) {
    final xml = _xml(path);
    final data = _child(xml?.rootElement, 'sheetData');
    if (data == null) return;
    var maxCol = 0;
    final rows = <List<String>>[];
    for (final row in _children(data, 'row')) {
      final cells = <String>[];
      for (final c in _children(row, 'c')) {
        final ref = _attr(c, 'r') ?? '';
        final col = _colIndex(ref);
        final t = _attr(c, 't');
        String value;
        final v = _child(c, 'v')?.innerText ?? '';
        if (t == 's') {
          final idx = int.tryParse(v.trim());
          value = idx != null && idx >= 0 && idx < shared.length ? shared[idx] : '';
        } else if (t == 'inlineStr') {
          value = _desc(c, 't').map((e) => e.innerText).join();
        } else if (t == 'b') {
          value = v.trim() == '1' ? 'TRUE' : 'FALSE';
        } else {
          value = v;
        }
        while (cells.length < col) {
          cells.add('');
        }
        if (cells.length == col) {
          cells.add(value);
        } else {
          cells[col] = value;
        }
        if (col + 1 > maxCol) maxCol = col + 1;
      }
      rows.add(cells);
    }
    if (rows.isEmpty) return;
    for (final r in rows) {
      while (r.length < maxCol) {
        r.add('');
      }
    }
    // 列宽（字符数 -> pt）：Excel 默认宽约 8.43 字符 ≈ 64px ≈ 48pt
    final cols = <double>[];
    final colsEl = _child(xml!.rootElement, 'cols');
    final widths = <int, double>{};
    if (colsEl != null) {
      for (final col in _children(colsEl, 'col')) {
        final min = _attrNum(col, 'min')?.toInt() ?? 1;
        final max = _attrNum(col, 'max')?.toInt() ?? min;
        final w = _attrNum(col, 'width') ?? 8.43;
        for (var i = min; i <= max; i++) {
          widths[i - 1] = w;
        }
      }
    }
    for (var i = 0; i < maxCol; i++) {
      cols.add((widths[i] ?? 8.43) * 6.2 + 5);
    }
    final total = cols.fold<double>(0, (a, b) => a + b);
    final available = PdfPageFormat.a4.width - 40;
    final scale = total > available ? available / total : 1.0;
    final format = PdfPageFormat.a4.copyWith(marginLeft: 20, marginRight: 20, marginTop: 20, marginBottom: 20);
    final tableRows = <pw.TableRow>[];
    for (final r in rows) {
      final cells = <pw.Widget>[];
      for (final text in r) {
        cells.add(pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 1.5),
          child: pw.Text(
            text,
            maxLines: 3,
            overflow: pw.TextOverflow.clip,
            style: const pw.TextStyle(fontSize: 8),
          ),
        ));
      }
      tableRows.add(pw.TableRow(children: cells));
    }
    doc.addPage(pw.MultiPage(
      pageFormat: format,
      theme: doc.theme,
      build: (_) => [
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 4),
          child: pw.Text('工作表 $index', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        ),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
          columnWidths: {
            for (var i = 0; i < cols.length; i++) i: pw.FixedColumnWidth(cols[i] * scale),
          },
          children: tableRows,
        ),
      ],
    ));
    OfficePdf._pageCount++;
  }
}
