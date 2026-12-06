import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../app/theme.dart';
import '../providers/compress_state.dart';
import '../providers/convert_state.dart';
import '../services/convert_service.dart';
import '../widgets/batch_mode_sheet.dart';
import '../widgets/convert_section.dart';
import '../widgets/doc_mode_sheet.dart';
import '../widgets/dimini_logo.dart';
import '../widgets/file_tile.dart';
import '../widgets/result_sheet.dart';
import '../widgets/upload_card.dart';
import '../widgets/unzip_section.dart';
import '../services/unzip_service.dart';
import 'unzip_page.dart';
import 'file_viewer_page.dart';
import 'image_order_page.dart';

class HomePage extends StatefulWidget {
  final bool contentVisible;
  const HomePage({super.key, this.contentVisible = true});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// 拖动时页面要能自动滚动，所以列表必须有 controller。
  final ScrollController _scroll = ScrollController();

  /// 拖动中的指针全局坐标：转换模块靠它算"离哪张卡片最近"。
  final ValueNotifier<Offset?> _dragPos = ValueNotifier<Offset?>(null);

  Timer? _autoScroll;
  int _autoScrollDir = 0;
  double _autoScrollSpeed = 14;

  /// 拖动是否还在进行：定时器靠它兜底，避免 onDragEnd 没收到时页面一直往一个方向滑。
  bool _dragging = false;


  @override
  void dispose() {
    _autoScroll?.cancel();
    _scroll.dispose();
    _dragPos.dispose();
    super.dispose();
  }

  void _onDragStart() {
    _dragging = true;
  }

  /// 拖到屏幕上下边缘时自动滚动页面（手指不动，页面自己走）。
  ///
  /// 上下各留 22% 屏高作为"热区"，越靠近边缘滚得越快：
  /// 换了字体大小之后页面变长，只在最后 180px 才滚动会让人以为"拖不动"。
  void _onDragUpdate(Offset global) {
    _dragPos.value = global;
    final h = MediaQuery.of(context).size.height;
    final zone = h * 0.22;
    int dir = 0;
    double speed = 0;
    if (global.dy < zone) {
      dir = -1;
      speed = 6 + 18 * ((zone - global.dy) / zone);
    } else if (global.dy > h - zone) {
      dir = 1;
      speed = 6 + 18 * ((global.dy - (h - zone)) / zone);
    }
    if (dir == 0) {
      if (_autoScrollDir != 0) {
        _autoScrollDir = 0;
        _autoScroll?.cancel();
        _autoScroll = null;
      }
      return;
    }
    _autoScrollDir = dir;
    _autoScrollSpeed = speed.clamp(6, 24);
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      // 拖动已结束（或收不到 onDragEnd 的异常情况）就立刻停，否则页面会被定时器
      // 一直推到一个方向，看起来像"卡住划不动"。
      if (!_dragging || _dragPos.value == null || _autoScrollDir == 0) {
        _autoScroll?.cancel();
        _autoScroll = null;
        _autoScrollDir = 0;
        return;
      }
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      final next = (pos.pixels + _autoScrollDir * _autoScrollSpeed)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if (next != pos.pixels) _scroll.jumpTo(next);
    });
  }

  /// 兜底：任何一个指针抬起/取消都立刻停掉自动滚屏。
  /// 这比只依赖 LongPressDraggable 的 onDragEnd 可靠——手势被系统截走时它可能不回调。
  void _stopAutoScroll() {
    _dragging = false;
    _autoScrollDir = 0;
    _autoScroll?.cancel();
    _autoScroll = null;
    _dragPos.value = null;
  }

  void _onDragEnd() {
    _dragging = false;
    _autoScrollDir = 0;
    _autoScroll?.cancel();
    _autoScroll = null;
    _dragPos.value = null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: compressState,
      builder: (context, _) {
        final st = compressState;
        final fg = Theme.of(context).textTheme.bodyLarge!.color!;
        final muted = fg.withValues(alpha: 0.6);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
        final percent = (st.ratio * 100).round();

        return Listener(
          onPointerUp: (_) => _stopAutoScroll(),
          onPointerCancel: (_) => _stopAutoScroll(),
          child: SafeArea(
            bottom: false,
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                child: DiminiLogo(height: 27, color: brand),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOut,
                  opacity: widget.contentVisible ? 1 : 0,
                  // 用 SingleChildScrollView + Column 而不是 ListView：
                  // ListView 会回收滚出可视区的子项，而"长按拖拽"的源卡片一旦被回收，
                  // Draggable 就被销毁、拖动立刻中断——表现就是拖动时页面只能滚一小段、
                  // 回不到顶部（字体越大页面越长越明显）。Column 全部保活，拖动就不会断。
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                    child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (st.running)
                        SizedBox(height: 320, child: _ProgressCard(st, brand))
                      else ...[
                        if (!st.hasFiles) ...[
                          Text('让文件小一点', style: TextStyle(fontSize: 14, color: muted)),
                          const SizedBox(height: 24),
                          UploadCard(onTap: _pickSource),
                        ] else ...[
                          Text('已选 ${st.files.length} 个文件', style: TextStyle(fontSize: 14, color: muted)),
                          const SizedBox(height: 12),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 220),
                            child: SingleChildScrollView(
                              child: Column(
                                children: [
                                  for (final f in st.files)
                                    FileTile(
                                      key: ValueKey(f.path),
                                      file: f,
                                      onRemove: () => st.removeFile(f),
                                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FileViewerPage(path: f.path))),
                                      onDragStart: _onDragStart,
                                      onDragUpdate: _onDragUpdate,
                                      onDragEnd: _onDragEnd,
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _pickSource,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('添加更多文件'),
                          ),
                        ],
                        if (st.error.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(st.error, style: const TextStyle(fontSize: 13, color: Color(0xFFD32F2F))),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('压缩比例', style: TextStyle(fontSize: 18, color: fg.withValues(alpha: 0.8))),
                            Text('$percent%', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: brand)),
                          ],
                        ),
                        Slider(
                          value: st.ratio,
                          min: 0.1,
                          divisions: 9,
                          label: '$percent%',
                          onChanged: st.running ? null : st.setRatio,
                        ),
                        Text('比例越高画质越好、体积越大', style: TextStyle(fontSize: 12, color: muted)),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          height: 56,
                          child: FilledButton(
                            onPressed: st.running || !st.hasFiles ? null : _start,
                            child: const Text('开始压缩', style: TextStyle(fontSize: 18)),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ConvertSection(onTap: _convert, onDropFile: _convertDropped, dragPosition: _dragPos),
                        const SizedBox(height: 16),
                        UnzipSection(onPick: _pickArchive, onDropFile: _openUnzip, dragPosition: _dragPos),
                      ],
                    ],
                    ),
                    ),
                  ),
                ),
            ],
            ),
          ),
        );
      },
    );
  }

  /// 点上传图标：直接从本地文件选择。
  /// （Android 13+ 起系统不再允许直接读微信/QQ 私有目录，微信/QQ 里的文件走
  ///  "用其他应用打开 → Dimini" 的系统分享入口，不再单独做导入菜单）
  Future<void> _pickSource() async {
    await compressState.pickFiles();
  }
  /// 点"解压压缩包"：选一个压缩包进解压页。
  Future<void> _pickArchive() async {
    if (compressState.running || convertState.running) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('正在处理别的任务，稍等一下')));
      return;
    }
    // 用 FileType.any 而不是按扩展名过滤：Android 的 MimeTypeMap 里没有
    // 7z / xz / zst 这些类型，按扩展名过滤会让这些文件在选择器里直接消失。
    final picked = await FilePicker.pickFiles(dialogTitle: '选择压缩包');
    if (picked.isEmpty || !mounted) return;
    final path = picked.first.path;
    if (path == null) return;
    await _openUnzip(path);
  }

  /// 长按文件卡片拖到"解压"模块松手：同一个入口，按路径打开。
  Future<void> _openUnzip(String path) async {
    if (UnzipService.supports(path) == false) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('这个文件不是压缩包，换成 zip / 7z / rar 试试')));
      return;
    }
    try {
      await UnzipService.validate(path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(UnzipService.humanError(e))));
      return;
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UnzipPage(archivePath: path, displayName: path.split(RegExp(r'[/\\]')).last)),
    );
  }
  Future<void> _convert(ConvertTarget target) async {
    var imageFormat = 'jpg';
    var pptxMode = 'layout';
    if (target.id == 'image_format') {
      imageFormat = await _pickImageFormat() ?? '';
      if (imageFormat.isEmpty || !mounted) return;
    }
    if (target.id == 'pdf_to_pptx') {
      pptxMode = await _pickPptxMode() ?? '';
      if (pptxMode.isEmpty || !mounted) return;
    }
    // 办公文档不要按扩展名过滤：Android 的 MimeTypeMap 对 .ppt/.doc/.xls 这类
    // 老格式、以及某些定制系统上的 OOXML 映射并不完整，按扩展名过滤会出现
    // "文件在选择器里能看见、但点了没反应"。这里放开类型，选完自己校验。
    final officeTargets = {
      'docx_to_pdf',
      'pptx_to_pdf',
      'xlsx_to_pdf',
      'pdf_to_docx',
      'pdf_to_pptx',
      'pdf_to_xlsx',
    };
    final isOffice = officeTargets.contains(target.id);
    final picked = isOffice
        ? await FilePicker.pickFiles(dialogTitle: '选择文件')
        : await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: target.accept);
    var paths = picked.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty || !mounted) return;
    if (isOffice) {
      final lowerAccept = target.accept.map((e) => '.$e').toList();
      paths = paths
          .where((path) => lowerAccept.any((ext) => path.toLowerCase().endsWith(ext)))
          .toList();
      if (paths.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('请选择 ${target.accept.map((e) => e.toUpperCase()).join(' / ')} 文件')),
        );
        return;
      }
    }
    await _runConvert(target, paths, imageFormat: imageFormat, pptxMode: pptxMode);
  }

  /// 把首页已选的文件（长按拖拽）直接丢进某个转换目标里。
  Future<void> _convertDropped(ConvertTarget target, String path) async {
    if (compressState.running) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('正在压缩，等这一批完成后再转换')));
      return;
    }
    if (convertState.running) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('上一个转换还没结束')));
      return;
    }
    var imageFormat = 'jpg';
    var pptxMode = 'layout';
    if (target.id == 'image_format') {
      imageFormat = await _pickImageFormat() ?? '';
      if (imageFormat.isEmpty || !mounted) return;
    }
    if (target.id == 'pdf_to_pptx') {
      pptxMode = await _pickPptxMode() ?? '';
      if (pptxMode.isEmpty || !mounted) return;
    }
    await _runConvert(target, [path], imageFormat: imageFormat, pptxMode: pptxMode);
  }

  Future<void> _runConvert(
    ConvertTarget target,
    List<String> inputPaths, {
    String imageFormat = 'jpg',
    String pptxMode = 'layout',
  }) async {
    var paths = inputPaths;
    if (target.id == 'images_to_pdf' && paths.length > 1) {
      final ordered = await Navigator.push<List<String>>(
        context,
        MaterialPageRoute(builder: (_) => ImageOrderPage(paths: paths)),
      );
      if (ordered == null || ordered.isEmpty || !mounted) return;
      paths = ordered;
    }
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ListenableBuilder(
        listenable: convertState,
        builder: (_, _) => AlertDialog(
          content: Row(
            children: [
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 18),
              Expanded(child: Text(convertState.status, style: const TextStyle(fontSize: 14))),
            ],
          ),
        ),
      ),
    );
    final ok = await convertState.run(paths, target, imageFormat: imageFormat, pptxMode: pptxMode);
    if (!mounted) return;
    Navigator.pop(context);
    if (!ok) {
      final message = convertState.error;
      if (message.contains('旧版')) {
        await _showLegacyOfficeSheet(message, paths.first);
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (_) => _ConvertResultSheet(
        fileName: p.basename(convertState.lastOutput),
        onSave: () async {
          final saved = await convertState.saveLast();
          if (!mounted) return;
          // 提示条会被底部弹层挡住，先关掉弹层再提示
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
            content: Text(saved
                ? '已保存到手机 下载/Dimini 文件夹'
                : '保存失败：${compressState.lastSaveError ?? '请检查存储空间后重试'}'),
          ));
        },
        onShare: () => convertState.shareLast(),
        onClose: () => Navigator.pop(context),
      ),
    );
  }

  /// 旧版 .doc/.xls/.ppt 没法在端上排版：给一条能走通的路（交给 WPS/Office 另存为）。
  Future<void> _showLegacyOfficeSheet(String message, String path) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (sheetContext) => Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('旧版 Office 格式',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(message,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: Theme.of(context).textTheme.bodySmall?.color,
                )),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(sheetContext);
                  convertState.sharePath(path);
                },
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('用其他应用打开'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('知道了'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// PDF 转 PPT 两种方式
  Future<String?> _pickPptxMode() => showModalBottomSheet<String>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        builder: (ctx) {
          final fg = Theme.of(ctx).textTheme.bodyLarge!.color!;
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
          Widget row(String title, String desc, String value, bool checked) => ListTile(
                leading: Icon(checked ? Icons.radio_button_checked : Icons.radio_button_off, color: brand),
                title: Text(title),
                subtitle: Text(desc, style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.55))),
                onTap: () => Navigator.pop(ctx, value),
              );
          return Container(
            decoration: BoxDecoration(
              color: Theme.of(ctx).scaffoldBackgroundColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('PDF 转 PPT，用哪种方式？', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: fg)),
                const SizedBox(height: 8),
                row('版式保真（推荐）', '每一页原样变成一张幻灯片，排版、图片、表格都和 PDF 一样；文字不能编辑', 'layout', true),
                row('文字可编辑', '把 PDF 里的文字和图片提取出来重新排版，文字能改，但排版会和原来不一样', 'text', false),
              ],
            ),
          );
        },
      );

  Future<String?> _pickImageFormat() => showModalBottomSheet<String>(
        context: context,
        builder: (_) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('转换成哪种图片格式？', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              for (final f in const {'jpg': 'JPG（体积小）', 'png': 'PNG（透明无损）', 'webp': 'WebP（又小又清晰）'}.entries)
                ListTile(
                  title: Text(f.value),
                  onTap: () => Navigator.pop(context, f.key),
                ),
            ],
          ),
        ),
      );

  void _start() async {
    if (compressState.files.length > 1) {
      final batch = await BatchModeSheet.show(context, compressState.files.length);
      if (batch == null || !mounted) return;
      compressState.batchMode = batch;
    }
    if (compressState.hasDocument && (compressState.batchMode != 'zip' || compressState.files.length == 1)) {
      final mode = await DocModeSheet.show(context);
      if (mode == null || !mounted) return;
      compressState.docMode = mode;
    }
    await compressState.start();
    if (!mounted) return;
    final st = compressState;
    if (st.error.isEmpty && st.lastResult != null) {
      await showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        builder: (_) => ResultSheet(
          original: st.lastResult!.originalSize,
          compressed: st.lastResult!.compressedSize,
          onSave: () async {
            final ok = await st.saveToPhone(st.lastOutputs);
            if (!mounted) return;
            // 提示条会被底部弹层挡住，先关掉弹层再提示
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(ok
                  ? '已保存到手机 下载/Dimini 文件夹'
                  : '保存失败：${st.lastSaveError ?? '请检查存储空间后重试'}'),
            ));
          },
          onShare: () => st.shareLast(),
          onClose: () => Navigator.pop(context),
        ),
      );
      st.lastResult = null;
    }
  }
}

class _ConvertResultSheet extends StatelessWidget {
  final String fileName;
  final VoidCallback onSave;
  final VoidCallback onShare;
  final VoidCallback onClose;
  const _ConvertResultSheet({required this.fileName, required this.onSave, required this.onShare, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_outline, color: DiminiColors.green, size: 28),
              const SizedBox(width: 12),
              Text('转换完成', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: fg)),
            ],
          ),
          const SizedBox(height: 12),
          Text(fileName, style: TextStyle(fontSize: 15, color: fg.withValues(alpha: 0.7))),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(onPressed: onSave, child: const Text('保存到手机', style: TextStyle(fontSize: 16))),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton(onPressed: onShare, child: const Text('转发', style: TextStyle(fontSize: 16))),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: TextButton(onPressed: onClose, child: const Text('关闭')),
          ),
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final CompressState st;
  final Color brand;
  const _ProgressCard(this.st, this.brand);

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodyLarge!.color!.withValues(alpha: 0.6);
    final files = st.totalCount > 1 ? '（第 ${st.currentIndex}/${st.totalCount} 个）' : '';
    return Center(
      key: const ValueKey('progress'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 56,
                  height: 56,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: st.progress),
                    duration: const Duration(milliseconds: 600),
                    curve: const Cubic(0.33, 1, 0.68, 1),
                    builder: (_, v, _) => CircularProgressIndicator(value: v, color: brand, strokeWidth: 5),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('正在压缩$files', style: TextStyle(fontSize: 13, color: muted)),
                      const SizedBox(height: 6),
                      Text(st.currentName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: st.progress),
                  duration: const Duration(milliseconds: 600),
                  curve: const Cubic(0.33, 1, 0.68, 1),
                  builder: (_, v, _) => Text('${(v * 100).round()}%',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: brand)),
                ),
              ],
            ),
            const SizedBox(height: 28),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: st.progress),
                duration: const Duration(milliseconds: 600),
                curve: const Cubic(0.33, 1, 0.68, 1),
                builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 8, color: brand,
                    backgroundColor: brand.withValues(alpha: 0.15)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
