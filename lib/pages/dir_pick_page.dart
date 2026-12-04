import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../models/compress_record.dart';
import '../widgets/brand_header.dart';
import 'file_viewer_page.dart';

/// 软件内列出某个目录（微信 / QQ 接收目录）里的文件，可多选导入，点一下可预览
class DirPickPage extends StatefulWidget {
  final String title;
  final List<String> dirs;
  const DirPickPage({super.key, required this.title, required this.dirs});

  @override
  State<DirPickPage> createState() => _DirPickPageState();
}

class _DirPickPageState extends State<DirPickPage> {
  List<File> _files = [];
  final Set<String> _selected = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final all = <File>[];
    for (final d in widget.dirs) {
      try {
        all.addAll(Directory(d).listSync().whereType<File>());
      } catch (_) {}
    }
    all.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    _files = all;
    _loading = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? const Color(0xFF4CC38A) : const Color(0xFF067945);
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 18, 0),
              child: Row(
                children: [
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_ios_new, size: 20)),
                  Expanded(child: BrandHeader(subtitle: widget.title)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Text(_files.isEmpty ? '' : '共 ${_files.length} 个文件 · 按时间排序', style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5))),
                  const Spacer(),
                  if (_files.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        if (_selected.length == _files.length) {
                          _selected.clear();
                        } else {
                          _selected
                            ..clear()
                            ..addAll(_files.map((f) => f.path));
                        }
                      }),
                      child: Text(_selected.length == _files.length ? '取消全选' : '全选'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _files.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.folder_open, size: 56, color: fg.withValues(alpha: 0.2)),
                              const SizedBox(height: 10),
                              Text('这个目录里还没有文件\n微信里接收的文件会保存在这里', textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.5))),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
                          itemCount: _files.length,
                          itemBuilder: (_, i) {
                            final f = _files[i];
                            final name = p.basename(f.path);
                            final sel = _selected.contains(f.path);
                            final type = fileType(name);
                            final icon = switch (type) {
                              'image' => Icons.image_outlined,
                              'video' => Icons.movie_outlined,
                              'audio' => Icons.audiotrack_outlined,
                              _ => Icons.description_outlined,
                            };
                            final date = f.lastModifiedSync();
                            final dateStr = '${date.month}月${date.day}日 ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8),
                                borderRadius: BorderRadius.circular(12),
                                border: sel ? Border.all(color: brand, width: 1.5) : null,
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onLongPress: () => setState(() => sel ? _selected.remove(f.path) : _selected.add(f.path)),
                                onTap: () async {
                                  if (_selected.isNotEmpty) {
                                    setState(() => sel ? _selected.remove(f.path) : _selected.add(f.path));
                                    return;
                                  }
                                  await Navigator.push(context, MaterialPageRoute(builder: (_) => FileViewerPage(path: f.path)));
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  child: Row(
                                    children: [
                                      Icon(icon, color: fg.withValues(alpha: 0.7)),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                                            const SizedBox(height: 3),
                                            Text('$dateStr · ${formatSize(f.lengthSync())}   长按多选',
                                                style: TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.5))),
                                          ],
                                        ),
                                      ),
                                      if (sel) Icon(Icons.check_circle, color: brand),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
            if (_selected.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, _selected.toList()),
                    child: Text('导入 ${_selected.length} 个文件', style: const TextStyle(fontSize: 16)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
