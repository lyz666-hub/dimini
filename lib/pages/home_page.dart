import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import '../app/theme.dart';
import '../providers/compress_state.dart';
import '../providers/convert_state.dart';
import '../services/convert_service.dart';
import '../widgets/batch_mode_sheet.dart';
import '../widgets/convert_section.dart';
import '../widgets/doc_mode_sheet.dart';
import '../widgets/file_tile.dart';
import '../widgets/result_sheet.dart';
import '../widgets/source_sheet.dart';
import '../widgets/upload_card.dart';
import 'dir_pick_page.dart';
import 'file_viewer_page.dart';
import 'image_order_page.dart';

class HomePage extends StatefulWidget {
  final bool contentVisible;
  const HomePage({super.key, this.contentVisible = true});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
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

        return SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                child: Text('Dimini', style: TextStyle(fontFamily: 'MaShanZheng', fontSize: 36, color: brand, height: 1)),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOut,
                  opacity: widget.contentVisible ? 1 : 0,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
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
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: st.files.length,
                              itemBuilder: (_, i) => FileTile(
                                file: st.files[i],
                                onRemove: () => st.removeFile(st.files[i]),
                                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FileViewerPage(path: st.files[i].path))),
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
                        ConvertSection(onTap: _convert),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 点上传图标：弹三行来源（微信 / QQ / 本地）
  Future<void> _pickSource() async {
    final source = await SourceSheet.show(context);
    if (source == null || !mounted) return;
    if (source == 'local') {
      await compressState.pickFiles();
      return;
    }
    final dirs = source == 'wechat' ? CompressState.wechatDirs : CompressState.qqDirs;
    final title = source == 'wechat' ? '微信聊天文件' : 'QQ聊天文件';
    var readable = CompressState.readableDirs(dirs);
    if (readable.isEmpty) {
      final granted = await Permission.manageExternalStorage.request();
      if (granted.isGranted) readable = CompressState.readableDirs(dirs);
    }
    if (!mounted) return;
    if (readable.isNotEmpty) {
      final picked = await Navigator.push<List<String>>(
        context,
        MaterialPageRoute(builder: (_) => DirPickPage(title: title, dirs: readable)),
      );
      if (picked != null && picked.isNotEmpty) await compressState.addPaths(picked);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('系统不允许 Dimini 直接读取这个目录，已打开系统选择器；也可以在微信里点“用其他应用打开 → Dimini”'),
    ));
    final picked = await FilePicker.pickFiles(initialDirectory: dirs.first);
    if (picked.isNotEmpty) await compressState.addPaths(picked.map((f) => f.path).whereType<String>().toList());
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
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: target.accept);
    var paths = picked.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty || !mounted) return;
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(convertState.error)));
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
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(saved ? '已保存到手机 下载/Dimini 文件夹' : '保存失败，请用“转发”里的保存到文件')));
        },
        onShare: () => convertState.shareLast(),
        onClose: () => Navigator.pop(context),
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
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(ok ? '已保存到手机 下载/Dimini 文件夹' : '保存失败，请用“分享”里的保存到文件'),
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
