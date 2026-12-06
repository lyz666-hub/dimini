import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app/theme.dart';
import '../models/compress_record.dart';
import '../providers/compress_state.dart';
import '../services/unzip_service.dart';
import '../widgets/brand_header.dart';
import 'file_viewer_page.dart';

/// 解压进度页：进入后自动开始解压，完成后跳到 [ExtractedPage]。
class UnzipPage extends StatefulWidget {
  final String archivePath;
  final String displayName;

  const UnzipPage({super.key, required this.archivePath, required this.displayName});

  @override
  State<UnzipPage> createState() => _UnzipPageState();
}

class _UnzipPageState extends State<UnzipPage> {
  double _progress = 0;
  String _log = '正在准备解压…';
  String? _error;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
      _progress = 0;
      _log = '正在准备解压…';
    });
    final archiveFile = File(widget.archivePath);
    var outDir = '';
    try {
      final docs = await getApplicationDocumentsDirectory();
      final root = p.join(docs.path, 'unzipped');
      await Directory(root).create(recursive: true);
      final stamp = _timestamp(DateTime.now());
      var base = _safeName(p.basenameWithoutExtension(widget.displayName));
      if (base.isEmpty) base = '压缩包';
      outDir = p.join(root, '${base}_$stamp');
      var index = 1;
      while (await Directory(outDir).exists()) {
        outDir = p.join(root, '${base}_${stamp}_$index');
        index++;
      }
      final archiveSize = await archiveFile.length();
      final result = await UnzipService.extractAll(
        widget.archivePath,
        outDir,
        onProgress: (double value) {
          if (!mounted) return;
          setState(() {
            _progress = value.clamp(0.0, 1.0);
          });
        },
        onLog: (String text) {
          if (!mounted) return;
          setState(() {
            _log = text;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _progress = 1;
        _log = '解压完成';
      });
      // 历史记录：失败也不影响用户看文件。
      try {
        await compressState.addRecord(CompressRecord(
          fileName: widget.displayName,
          type: 'unzip',
          outputPath: outDir,
          originalSize: archiveSize,
          compressedSize: result.totalBytes,
          ratio: 1,
          createdAt: DateTime.now(),
        ));
      } catch (_) {
        // 记录失败不打断解压流程。
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => ExtractedPage(
          dir: outDir,
          title: widget.displayName,
          totalBytes: result.totalBytes,
        ),
      ));
    } catch (e) {
      if (outDir.isNotEmpty) {
        try {
          await Directory(outDir).delete(recursive: true);
        } catch (_) {
          // 清理没解完的目录，失败也无所谓。
        }
      }
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = UnzipService.humanError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = theme.textTheme.bodyLarge!.color!;
    final isDark = theme.brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    final card = (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        foregroundColor: fg,
        elevation: 0,
        title: const Text('解压压缩包', style: TextStyle(fontSize: 16)),
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BrandHeader(subtitle: widget.displayName),
              const SizedBox(height: 28),
              if (_error != null)
                _buildError(fg, brand, card)
              else
                _buildProgress(fg, brand, card),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProgress(Color fg, Color brand, Color card) {
    final percent = (_progress * 100).clamp(0, 100).toStringAsFixed(0);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: brand.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(Icons.folder_zip_outlined, color: brand, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '正在解压 ${widget.displayName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, color: fg, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _log,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
              Text('$percent%', style: TextStyle(fontSize: 13, color: brand, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _progress <= 0 ? null : _progress,
              minHeight: 6,
              backgroundColor: fg.withValues(alpha: 0.12),
              color: brand,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '解压过程中请不要退出页面，大文件需要一点时间',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.45)),
          ),
        ],
      ),
    );
  }

  Widget _buildError(Color fg, Color brand, Color card) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 26, 18, 22),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.error_outline, size: 46, color: fg.withValues(alpha: 0.45)),
          const SizedBox(height: 14),
          Text(
            '解压失败',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: fg, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            _error ?? '解压失败，请稍后重试',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.5, color: fg.withValues(alpha: 0.65)),
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _running ? null : _start,
            child: const Text('重试'),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('返回', style: TextStyle(color: fg.withValues(alpha: 0.7))),
          ),
        ],
      ),
    );
  }

  static String _timestamp(DateTime time) {
    String two(int value) => value < 10 ? '0$value' : '$value';
    return '${time.year}${two(time.month)}${two(time.day)}'
        '${two(time.hour)}${two(time.minute)}${two(time.second)}';
  }

  static String _safeName(String name) {
    return name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_').trim();
  }
}

/// 解压结果页：列出解压出来的文件，可以预览、多选保存到手机。
class ExtractedPage extends StatefulWidget {
  final String dir;
  final String title;
  final int totalBytes;

  const ExtractedPage({super.key, required this.dir, required this.title, this.totalBytes = 0});

  @override
  State<ExtractedPage> createState() => _ExtractedPageState();
}

class _ExtractedPageState extends State<ExtractedPage> {
  List<_ExtractedItem> _items = <_ExtractedItem>[];
  final Set<String> _selected = <String>{};
  bool _loading = true;
  bool _selecting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final directory = Directory(widget.dir);
      if (!await directory.exists()) {
        throw FileSystemException('目录不存在', widget.dir);
      }
      final items = <_ExtractedItem>[];
      await for (final entity in directory.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: widget.dir);
        var size = 0;
        try {
          size = await entity.length();
        } catch (_) {
          size = 0;
        }
        items.add(_ExtractedItem(path: entity.path, rel: rel, size: size));
      }
      items.sort((a, b) => a.rel.toLowerCase().compareTo(b.rel.toLowerCase()));
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取解压目录失败，请返回后重新解压一次';
      });
    }
  }

  int get _totalBytes {
    if (widget.totalBytes > 0) return widget.totalBytes;
    var total = 0;
    for (final item in _items) {
      total += item.size;
    }
    return total;
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selected.length == _items.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_items.map((item) => item.path));
      }
    });
  }

  Future<void> _save({required bool onlySelected}) async {
    final paths = onlySelected
        ? _items.where((item) => _selected.contains(item.path)).map((item) => item.path).toList()
        : _items.map((item) => item.path).toList();
    if (paths.isEmpty) {
      _toast('还没有选择要保存的文件');
      return;
    }
    _toast('正在保存 ${paths.length} 个文件到手机…');
    var ok = false;
    try {
      ok = await compressState.saveToPhone(paths);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (ok) {
      setState(() {
        _selecting = false;
        _selected.clear();
      });
      _toast('已保存到手机 下载/Dimini');
    } else {
      _toast('保存失败，请检查手机存储空间或保存权限');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
    ));
  }

  void _openItem(_ExtractedItem item) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FileViewerPage(path: item.path),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = theme.textTheme.bodyLarge!.color!;
    final isDark = theme.brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    final allSelected = _items.isNotEmpty && _selected.length == _items.length;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _exitSelection();
      },
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: theme.scaffoldBackgroundColor,
          foregroundColor: fg,
          elevation: 0,
          title: Text(
            _selecting ? '已选 ${_selected.length} 项' : widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
          actions: [
            if (_selecting)
              TextButton(
                onPressed: _toggleSelectAll,
                child: Text(allSelected ? '取消全选' : '全选', style: TextStyle(color: brand)),
              )
            else
              IconButton(
                tooltip: '全部保存到手机',
                onPressed: _loading || _items.isEmpty ? null : () => _save(onlySelected: false),
                icon: const Icon(Icons.save_alt, size: 20),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _subtitle(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5)),
                      ),
                    ),
                    if (_selecting)
                      TextButton(
                        onPressed: _exitSelection,
                        child: Text('取消', style: TextStyle(color: fg.withValues(alpha: 0.6), fontSize: 13)),
                      ),
                  ],
                ),
              ),
              Expanded(child: _buildBody(fg, brand)),
              if (_selecting) _buildSaveBar(brand, fg),
            ],
          ),
        ),
      ),
    );
  }

  String _subtitle() {
    if (_loading) return '正在读取文件…';
    if (_items.isEmpty) return '这个压缩包里没有文件';
    return '共 ${_items.length} 个文件 · ${formatSize(_totalBytes)}';
  }

  Widget _buildBody(Color fg, Color brand) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 3));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 42, color: fg.withValues(alpha: 0.4)),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.65)),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('刷新')),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          '这个压缩包里没有文件',
          style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.5)),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
      itemCount: _items.length,
      itemBuilder: (BuildContext context, int index) {
        final item = _items[index];
        return _buildTile(context, item, _selected.contains(item.path), fg, brand);
      },
    );
  }

  Widget _buildTile(BuildContext context, _ExtractedItem item, bool selected, Color fg, Color brand) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: selected ? brand.withValues(alpha: 0.14) : cardColor,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (_selecting) {
              setState(() {
                if (selected) {
                  _selected.remove(item.path);
                } else {
                  _selected.add(item.path);
                }
              });
            } else {
              _openItem(item);
            }
          },
          onLongPress: () {
            setState(() {
              _selecting = true;
              _selected.add(item.path);
            });
          },
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: selected ? Border.all(color: brand, width: 1.5) : null,
            ),
            child: Row(
              children: [
                Icon(_iconFor(item.rel), size: 22, color: brand),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.rel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: fg),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        formatSize(item.size),
                        style: TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.5)),
                      ),
                    ],
                  ),
                ),
                if (_selecting)
                  Icon(
                    selected ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 20,
                    color: selected ? brand : fg.withValues(alpha: 0.3),
                  )
                else
                  Icon(Icons.chevron_right, size: 20, color: fg.withValues(alpha: 0.3)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSaveBar(Color brand, Color fg) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 20),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: fg.withValues(alpha: 0.08))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '已选 ${_selected.length} 项',
              style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.7)),
            ),
          ),
          FilledButton.icon(
            onPressed: _selected.isEmpty ? null : () => _save(onlySelected: true),
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('保存到手机'),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(String name) {
    final index = name.lastIndexOf('.');
    final ext = index < 0 ? '' : name.substring(index + 1).toLowerCase();
    switch (ext) {
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
      case 'webp':
      case 'bmp':
      case 'heic':
      case 'svg':
        return Icons.image_outlined;
      case 'mp4':
      case 'mov':
      case 'avi':
      case 'mkv':
      case 'webm':
      case '3gp':
        return Icons.movie_outlined;
      case 'mp3':
      case 'wav':
      case 'aac':
      case 'flac':
      case 'ogg':
      case 'm4a':
        return Icons.audiotrack;
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'doc':
      case 'docx':
      case 'rtf':
        return Icons.description_outlined;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_outlined;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_outlined;
      case 'zip':
      case '7z':
      case 'rar':
      case 'tar':
      case 'gz':
      case 'tgz':
        return Icons.folder_zip_outlined;
      case 'txt':
      case 'md':
      case 'log':
      case 'json':
      case 'xml':
        return Icons.text_snippet_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}

class _ExtractedItem {
  final String path;
  final String rel;
  final int size;

  const _ExtractedItem({required this.path, required this.rel, required this.size});
}
