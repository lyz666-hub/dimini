import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:video_player/video_player.dart';
import '../services/compress_service.dart';
import '../services/office_pdf.dart';
import '../services/pdf_page_sizes.dart';

/// 软件内预览：图片 / 视频 / 音频 / PDF 直接看，docx / pptx / xlsx 先转 PDF 再看，文本直接显示
class FileViewerPage extends StatefulWidget {
  final String path;
  const FileViewerPage({super.key, required this.path});

  @override
  State<FileViewerPage> createState() => _FileViewerPageState();
}

class _FileViewerPageState extends State<FileViewerPage> {
  VideoPlayerController? _video;
  AudioPlayer? _audio;
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration _total = Duration.zero;
  String? _pdfPath;
  int _pages = 0;
  String? _error;

  /// PDF 页渲染缓存：每个页码只渲染一次，滚动时复用同一份 Future。
  ///
  /// 之前直接在 itemBuilder 里 `FutureBuilder(future: _renderPage(i))`，
  /// 每次重建都会新起一个渲染任务、占位高度又和真实图片高度不同，
  /// ListView 在滚动中反复改变 extent，就会出现“滑到底又自动跳回尾部”。
  final Map<int, Future<Uint8List>> _pageFutures = {};
  final Map<int, Uint8List> _pageBytes = {};

  /// 每页的宽高比（width / height），拿不到时用 A4 兜底。
  ///
  /// 预览必须按真实比例占位：之前用固定的 SizedBox(height: 240) 占位，
  /// 图片加载后高度变成真实页高，ListView 的 extent 在滚动中反复变化，
  /// 滑到最底就会自动跳到末尾，最后几行看不全。
  List<double> _ratios = const [];

  String get _ext => CompressService.extOf(widget.path);

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final ext = _ext;
    try {
      if (ext == 'mp4' || ext == 'mkv' || ext == 'mov' || ext == 'webm' || ext == 'avi' || ext == 'm4v' || ext == '3gp') {
        _video = VideoPlayerController.file(File(widget.path))..initialize().then((_) => setState(() {}));
        _video!.addListener(() => setState(() => _playing = _video!.value.isPlaying));
      } else if (const ['mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg', 'opus'].contains(ext)) {
        _audio = AudioPlayer();
        _audio!.onDurationChanged.listen((d) => setState(() => _total = d));
        _audio!.onPositionChanged.listen((d) => setState(() => _pos = d));
        _audio!.onPlayerStateChanged.listen((s) => setState(() => _playing = s == PlayerState.playing));
        await _audio!.setSource(DeviceFileSource(widget.path));
      } else if (ext == 'pdf') {
        _pdfPath = widget.path;
        _ratios = await PdfPageSizes.ratios(widget.path);
      } else if (const ['docx', 'pptx', 'xlsx'].contains(ext)) {
        // 用自研渲染器转 PDF 预览：原生 convertFromOffice 只支持 base14+WinAnsi，
        // 中文会全变成 ?，预览里根本没法看。
        final bytes = OfficePdf.convert(
          await File(widget.path).readAsBytes(),
          ext == 'docx' ? OfficeKind.docx : ext == 'pptx' ? OfficeKind.pptx : OfficeKind.xlsx,
        );
        final tmp = await getTemporaryDirectory();
        final out = p.join(tmp.path, 'preview_${DateTime.now().millisecondsSinceEpoch}.pdf');
        await File(out).writeAsBytes(await bytes);
        _pdfPath = out;
      }
      final pdfPath = _pdfPath;
      if (pdfPath != null) {
        final pdf = Pdf();
        final src = await FileSource.open(File(pdfPath));
        try {
          _pages = (await pdf.info(PdfInput(src))).pageCount;
        } finally {
          await src.close();
          pdf.dispose();
        }
      }
    } catch (e) {
      _error = '无法预览这个文件';
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _video?.dispose();
    _audio?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final name = p.basename(widget.path);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        foregroundColor: fg,
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: TextStyle(color: fg.withValues(alpha: 0.7))))
          : switch (_ext) {
              'jpg' || 'jpeg' || 'png' || 'webp' || 'gif' || 'bmp' => Container(
                  color: Colors.black,
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: Center(child: Image.file(File(widget.path))),
                  ),
                ),
              'mp4' || 'mkv' || 'mov' || 'webm' || 'avi' || 'm4v' || '3gp' => Container(color: Colors.black, child: _videoBody()),
              'mp3' || 'wav' || 'flac' || 'aac' || 'm4a' || 'ogg' || 'opus' => _audioBody(fg),
              'pdf' || 'docx' || 'pptx' || 'xlsx' => _pdfBody(),
              'txt' || 'md' => _textBody(fg),
              _ => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.insert_drive_file_outlined, size: 64, color: fg.withValues(alpha: 0.3)),
                      const SizedBox(height: 12),
                      Text('这种格式暂不支持预览', style: TextStyle(color: fg.withValues(alpha: 0.7))),
                    ],
                  ),
                ),
            },
    );
  }

  Widget _videoBody() {
    final v = _video;
    if (v == null || !v.value.isInitialized) return const Center(child: CircularProgressIndicator());
    return GestureDetector(
      onTap: () => setState(() => v.value.isPlaying ? v.pause() : v.play()),
      child: Center(
        child: AspectRatio(
          aspectRatio: v.value.aspectRatio,
          child: Stack(
            alignment: Alignment.center,
            children: [
              VideoPlayer(v),
              if (!_playing) const Icon(Icons.play_circle_fill, size: 72, color: Colors.white70),
            ],
          ),
        ),
      ),
    );
  }

  Widget _audioBody(Color fg) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.audiotrack, size: 96, color: fg.withValues(alpha: 0.5)),
            const SizedBox(height: 28),
            Slider(
              value: _total.inMilliseconds == 0 ? 0 : (_pos.inMilliseconds / _total.inMilliseconds).clamp(0, 1),
              onChanged: (v) => _audio!.seek(Duration(milliseconds: (v * _total.inMilliseconds).round())),
            ),
            Text('${_fmt(_pos)} / ${_fmt(_total)}', style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 12)),
            const SizedBox(height: 16),
            IconButton(
              iconSize: 56,
              color: Colors.white,
              onPressed: () => _audio!.play(DeviceFileSource(widget.path)),
              icon: Icon(_playing ? Icons.pause_circle_outline : Icons.play_circle_fill),
            ),
          ],
        ),
      ),
    );
  }

  String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget _textBody(Color fg) {
    return FutureBuilder<String>(
      future: File(widget.path).readAsString(),
      builder: (_, s) => s.hasData
          ? ListView(padding: const EdgeInsets.all(20), children: [Text(s.data!, style: TextStyle(color: fg, fontSize: 14, height: 1.6))])
          : const Center(child: CircularProgressIndicator()),
    );
  }

  Widget _pdfBody() {
    if (_pdfPath == null || _pages == 0) return const Center(child: CircularProgressIndicator());
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      color: isDark ? const Color(0xFF1A1A1A) : const Color(0xFFE9E9E9),
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        physics: const ClampingScrollPhysics(),
        scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
        itemCount: _pages,
        // 用缓存的字节渲染：同一页只算一次，滚动到哪都不会重新起任务，
        // 也就不会因为 item 高度反复变化把滚动位置顶回末尾。
        itemBuilder: (_, i) {
          final ratio = i < _ratios.length ? _ratios[i] : PdfPageSizes.a4;
          final height = PdfPageSizes.heightFor(context, ratio);
          final cached = _pageBytes[i];
          final child = cached != null
              ? Image.memory(cached, gaplessPlayback: true, width: double.infinity, height: height, fit: BoxFit.contain)
              : FutureBuilder<Uint8List>(
                  future: _pageFuture(i),
                  builder: (_, s) {
                    if (s.hasData) {
                      return Image.memory(s.data!, gaplessPlayback: true, width: double.infinity, height: height, fit: BoxFit.contain);
                    }
                    return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                  },
                );
          // 高度先按页面真实比例固定：图片到货前后高度一致，滚动范围不会变，
          // 也就不会出现"滑到底自动跳到末尾"。
          return SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ClipRRect(borderRadius: BorderRadius.circular(6), child: child),
            ),
          );
        },
      ),
    );
  }

  /// 渲染排队：大文件（几十 MB、几百页）如果每页都并发开一个 isolate、
  /// 各自把整份 PDF 解析一遍，会把内存和 CPU 抢死，页面永远停在转圈。
  /// 这里用一条链把渲染串起来，一次只跑一页。
  Future<void> _renderQueue = Future.value();

  Future<Uint8List> _pageFuture(int i) {
    final cached = _pageBytes[i];
    if (cached != null) return Future.value(cached);
    return _pageFutures.putIfAbsent(i, () {
      final next = _renderQueue.then((_) => _renderPage(i));
      _renderQueue = next.then((_) {}).catchError((_) {});
      return next;
    });
  }

  Future<Uint8List> _renderPage(int i) async {
    final path = _pdfPath;
    if (path == null) return Uint8List(0);
    // 页面渲染是同步 FFI，放在主 isolate 上会把 UI 卡住（表现为返回键、
    // 滚动都没反应）。这里在独立 isolate 里新建 Pdf/FileSource 渲染，
    // 只把图片字节传回来。
    try {
      final bytes = await Isolate.run(() async {
        final pdf = Pdf();
        final src = await FileSource.open(File(path));
        try {
          final bmp = await pdf.readOnce(PdfInput(src)).bitmap(i, size: const PdfRenderSize.dpi(110));
          return bmp.bytes;
        } finally {
          await src.close();
          pdf.dispose();
        }
      });
      _pageBytes[i] = bytes;
      return bytes;
    } catch (_) {
      // 单页失败就留空白，不要让整页永远转圈
      return Uint8List(0);
    }
  }
}
