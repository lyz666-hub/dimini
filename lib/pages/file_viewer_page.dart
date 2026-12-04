import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:video_player/video_player.dart';
import '../services/compress_service.dart';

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
        final pdf = Pdf();
        try {
          _pages = (await pdf.info(PdfInput(await FileSource.open(File(widget.path))))).pageCount;
        } finally {
          pdf.dispose();
        }
      } else if (const ['docx', 'pptx', 'xlsx'].contains(ext)) {
        final bytes = await File(widget.path).readAsBytes();
        final pdf = Pdf();
        final sink = MemorySink();
        try {
          final fmt = ext == 'docx' ? PdfOfficeFormat.docx : ext == 'pptx' ? PdfOfficeFormat.pptx : PdfOfficeFormat.xlsx;
          await pdf.convertFromOffice(MemorySource(bytes), sink, format: fmt);
        } finally {
          pdf.dispose();
        }
        final tmp = await getTemporaryDirectory();
        final out = p.join(tmp.path, 'preview_${DateTime.now().millisecondsSinceEpoch}.pdf');
        await File(out).writeAsBytes(sink.takeBytes());
        _pdfPath = out;
        final pdf2 = Pdf();
        try {
          _pages = (await pdf2.info(PdfInput(MemorySource(await File(out).readAsBytes())))).pageCount;
        } finally {
          pdf2.dispose();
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
        itemCount: _pages,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FutureBuilder<Uint8List>(
            future: _renderPage(i),
            builder: (_, s) => s.hasData
                ? ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(s.data!))
                : const SizedBox(height: 240, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
          ),
        ),
      ),
    );
  }

  Future<Uint8List> _renderPage(int i) async {
    final pdf = Pdf();
    try {
      final bmp = await pdf.readOnce(PdfInput(await FileSource.open(File(_pdfPath!))))
          .bitmap(i, size: const PdfRenderSize.dpi(110));
      return bmp.bytes;
    } finally {
      pdf.dispose();
    }
  }
}
