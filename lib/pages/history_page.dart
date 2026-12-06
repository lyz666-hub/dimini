import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../models/compress_record.dart';
import '../providers/compress_state.dart';
import '../widgets/brand_header.dart';
import '../widgets/date_wheel_sheet.dart';
import 'file_viewer_page.dart';
import 'unzip_page.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  bool _loading = true;
  int _filter = 0;
  bool _selecting = false;
  final Set<String> _selected = {};
  String _query = '';
  DateTime? _date;

  @override
  void initState() {
    super.initState();
    _refresh(showSkeleton: true);
  }

  /// 重新读一遍 history.json：进入页面和下拉刷新都走这里，保证看到的是最新记录。
  Future<void> _refresh({bool showSkeleton = false}) async {
    if (showSkeleton && mounted) setState(() => _loading = true);
    try {
      await compressState.reloadHistory();
    } catch (_) {
      // 读盘失败也要收掉骨架，否则页面会永远停在加载态、连滑都滑不动
    }
    if (!mounted) return;
    if (_loading) setState(() => _loading = false);
  }

  static const _filters = ['全部', '图片', '视频', '音频', '文档', '转换', '解压'];
  static const _filterTypes = ['', 'image', 'video', 'audio', 'document', 'convert', 'unzip'];

  /// 搜索只看文件名
  bool _match(CompressRecord r) {
    final q = _query.trim().toLowerCase();
    return q.isEmpty || r.fileName.toLowerCase().contains(q);
  }

  /// 分类筛选：转换出来的文件按它本身的格式归类（转出来的 pdf 算文档、转出来的 jpg 算图片）
  bool _inFilter(CompressRecord r) {
    final f = _filterTypes[_filter];
    if (f.isEmpty) return true;
    if (f == 'convert') return r.type == 'convert';
    // 解压记录只出现在"解压"分类里，别被按扩展名归到文档/图片
    if (r.type == 'unzip') return f == 'unzip';
    return r.type == f || fileType(r.fileName) == f;
  }

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _onDate(CompressRecord r) => _date == null || _dayOf(r.createdAt) == _date;

  List<CompressRecord> _visible() => compressState.records
      .where(_inFilter)
      .where(_match)
      .where(_onDate)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  static String _dayLabel(DateTime d) {
    final today = _dayOf(DateTime.now());
    final day = _dayOf(d);
    if (day == today) return '今天';
    if (day == today.subtract(const Duration(days: 1))) return '昨天';
    const week = ['一', '二', '三', '四', '五', '六', '日'];
    final y = day.year == today.year ? '' : '${day.year}年';
    return '$y${day.month}月${day.day}日  周${week[day.weekday - 1]}';
  }

  List<Widget> _grouped(List<CompressRecord> list) {
    final widgets = <Widget>[];
    DateTime? current;
    for (final r in list) {
      final day = _dayOf(r.createdAt);
      if (day != current) {
        current = day;
        widgets.add(Padding(
          key: ValueKey('day-$day'),
          padding: EdgeInsets.only(top: widgets.isEmpty ? 0 : 14, bottom: 8, left: 2),
          child: Text(_dayLabel(day), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).textTheme.bodyLarge!.color!.withValues(alpha: 0.55))),
        ));
      }
      widgets.add(_RecordTile(
        key: ValueKey(r.id),
        r: r,
        selecting: _selecting,
        selected: _selected.contains(r.id),
        onTap: () => _selecting ? _toggle(r.id) : _openActions(r),
        onLongPress: () => setState(() {
          _selecting = true;
          _selected.add(r.id);
        }),
        onDelete: () async {
          if (await _confirmDelete(1)) await compressState.deleteRecords([r]);
        },
      ));
    }
    return widgets;
  }

  void _toggle(String key) => setState(() => _selected.contains(key) ? _selected.remove(key) : _selected.add(key));

  void _selectAll(List<CompressRecord> list) => setState(() {
        if (_selected.length == list.length) {
          _selected.clear();
        } else {
          _selected
            ..clear()
            ..addAll(list.map((r) => r.id));
        }
      });

  void _exitSelecting() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  Future<bool> _confirmDelete(int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(count > 1 ? '删除 $count 条记录？' : '删除这条记录？'),
        content: const Text('压缩后的文件会一起删除，原文件不受影响。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除', style: TextStyle(color: Color(0xFFD32F2F))),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _delete(List<CompressRecord> list) async {
    if (await _confirmDelete(list.length)) {
      await compressState.deleteRecords(list);
      _exitSelecting();
    }
  }

  Future<void> _save(List<CompressRecord> list) async {
    final ok = await compressState.saveToPhone(list.map((r) => r.outputPath).toList());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '已保存到手机 下载/Dimini 文件夹'
          : '保存失败：${compressState.lastSaveError ?? '请检查存储空间后重试'}'),
    ));
  }

  Future<void> _openActions(CompressRecord r) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.visibility_outlined),
              title: const Text('打开 / 预览'),
              onTap: () => Navigator.pop(context, 'open'),
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('转发（微信 / QQ 等）'),
              onTap: () => Navigator.pop(context, 'share'),
            ),
            ListTile(
              leading: const Icon(Icons.download_done_outlined),
              title: const Text('保存到手机'),
              onTap: () => Navigator.pop(context, 'save'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Color(0xFFD32F2F)),
              title: const Text('删除', style: TextStyle(color: Color(0xFFD32F2F))),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'open':
        if (r.type == 'unzip') {
          // 解压记录存的是解压出来的目录，直接进"已解压"页面浏览/保存
          if (Directory(r.outputPath).existsSync()) {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ExtractedPage(dir: r.outputPath, title: r.fileName, totalBytes: r.compressedSize),
              ),
            );
          } else if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('解压出来的文件已经被清理了')));
          }
          return;
        }
        if (File(r.outputPath).existsSync()) {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => FileViewerPage(path: r.outputPath)));
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('这个文件已经不在了，可能被清理过')));
        }
      case 'share':
        await compressState.shareRecord(r);
      case 'save':
        await _save([r]);
      case 'delete':
        await _delete([r]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? const Color(0xFF4CC38A) : const Color(0xFF067945);
    // 选择模式下点系统返回键：先退出选择，而不是直接退回桌面
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) _exitSelecting();
      },
      child: SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: BrandHeader(subtitle: _selecting ? '已选 ${_selected.length} 项' : '历史记录'),
                    ),
                    if (_selecting) ...[
                      ListenableBuilder(
                        listenable: compressState,
                        builder: (_, _) {
                          final list = _visible();
                          final all = list.isNotEmpty && _selected.length == list.length;
                          return TextButton(
                            onPressed: () => _selectAll(list),
                            child: Text(all ? '取消全选' : '全选'),
                          );
                        },
                      ),
                      TextButton(onPressed: _exitSelecting, child: const Text('取消')),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 38,
                        child: TextField(
                          style: const TextStyle(fontSize: 14),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                            prefixIcon: const Icon(Icons.search, size: 20),
                            prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 38),
                            hintText: '',
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () => setState(() => _query = ''),
                                  ),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(19)),
                          ),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 38,
                      height: 38,
                      child: IconButton.outlined(
                        onPressed: () async {
                          final picked = await DateWheelSheet.pick(context, initial: _date);
                          if (!mounted) return;
                          setState(() => _date = picked);
                        },
                        icon: const Icon(Icons.calendar_month_outlined, size: 20),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      if (_date != null) ...[
                        Chip(
                          visualDensity: VisualDensity.compact,
                          avatar: Icon(Icons.calendar_month_outlined, size: 16, color: Theme.of(context).colorScheme.onSecondaryContainer),
                          label: Text(_date!.year == DateTime.now().year ? '${_date!.month}月${_date!.day}日' : '${_date!.year}年${_date!.month}月${_date!.day}日'),
                          onDeleted: () => setState(() => _date = null),
                        ),
                        const SizedBox(width: 8),
                      ],
                      for (var i = 0; i < _filters.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text(_filters[i]),
                          selected: _filter == i,
                          onSelected: (_) => setState(() => _filter = i),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => RefreshIndicator(
                color: brand,
                onRefresh: _refresh,
                child: ListenableBuilder(
                  listenable: compressState,
                  builder: (_, _) {
                    final items = _items(constraints.maxHeight, fg);
                    return ListView.builder(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: items.length,
                      itemBuilder: (_, i) => items[i],
                    );
                  },
                ),
              ),
            ),
          ),
          if (_selecting)
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFD32F2F),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      onPressed: _selected.isEmpty ? null : () => _delete(_selectedRecords()),
                      child: const Text('删除'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: brand,
                        side: BorderSide(color: brand),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      onPressed: _selected.isEmpty ? null : () => compressState.shareRecords(_selectedRecords()),
                      child: const Text('转发'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      ),
    );
  }

  /// 列表项集合：骨架 / 空态 / 记录都放在同一个可滚动列表里。
  /// 早期版本用"加载态 ↔ 列表"整体替换，滚动中替换会让 Sliver 子节点在 paint
  /// 阶段找不到布局位置，抛 `Null check operator used on a null value`
  /// （childMainAxisPosition），表现为下拉刷新后整页卡死、划不动点不动。
  List<Widget> _items(double viewportHeight, Color fg) {
    if (_loading && compressState.records.isEmpty) {
      return [SizedBox(height: viewportHeight < 400 ? viewportHeight : 400, child: const _SkeletonList())];
    }
    final list = _visible();
    if (list.isEmpty) return [_placeholder(viewportHeight, fg)];
    return _grouped(list);
  }

  Widget _placeholder(double height, Color fg) {
    final filtered = _query.trim().isNotEmpty || _date != null;
    return SizedBox(
      height: height > 160 ? height - 60 : height,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(filtered ? Icons.search_off : Icons.history, size: filtered ? 56 : 64, color: fg.withValues(alpha: 0.2)),
            const SizedBox(height: 12),
            Text(
              filtered
                  ? (_query.trim().isNotEmpty ? '没有找到“${_query.trim()}”' : '${_date!.month}月${_date!.day}日没有记录')
                  : '还没有记录，压缩或转换后的文件会出现在这里',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: fg.withValues(alpha: 0.5)),
            ),
            if (filtered) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => setState(() {
                  _query = '';
                  _date = null;
                }),
                child: const Text('清除筛选'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<CompressRecord> _selectedRecords() =>
      compressState.records.where((r) => _selected.contains(r.id)).toList();

}

class _RecordTile extends StatelessWidget {
  final CompressRecord r;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Future<void> Function() onDelete;
  const _RecordTile({
    super.key,
    required this.r,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? const Color(0xFF4CC38A) : const Color(0xFF067945);
    final icon = switch (r.type) {
      'image' => Icons.image_outlined,
      'video' => Icons.movie_outlined,
      'audio' => Icons.audiotrack_outlined,
      'zip' || '7z' => Icons.folder_zip_outlined,
      'convert' => Icons.swap_horiz,
      _ => Icons.description_outlined,
    };
    final saved = (r.savedRatio * 100).round();
    final tile = Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA),
        borderRadius: BorderRadius.circular(12),
        border: selected ? Border.all(color: brand, width: 1.5) : null,
      ),
      child: Row(
        children: [
          if (selecting) ...[
            Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked, color: brand),
            const SizedBox(width: 12),
          ],
          Icon(icon, color: fg.withValues(alpha: 0.7)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
                const SizedBox(height: 4),
                Text(
                    r.type == 'convert'
                        ? '已转换为 ${p.extension(r.fileName).isEmpty ? '新格式' : p.extension(r.fileName)}  ${formatSize(r.compressedSize)}'
                        : r.type == 'unzip'
                            ? '已解压  ${formatSize(r.compressedSize)}'
                            : '${formatSize(r.originalSize)} → ${formatSize(r.compressedSize)}  省 $saved%',
                    style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.55))),
              ],
            ),
          ),
          if (!selecting) Icon(Icons.chevron_right, color: fg.withValues(alpha: 0.3)),
        ],
      ),
    );
    return _SwipeTile(
      enabled: !selecting,
      onTap: onTap,
      onLongPress: onLongPress,
      onDelete: onDelete,
      child: tile,
    );
  }
}

/// 左滑露出右侧一小块红色删除按钮，点一下才弹确认
class _SwipeTile extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Future<void> Function() onDelete;
  const _SwipeTile({
    required this.child,
    required this.enabled,
    required this.onTap,
    required this.onLongPress,
    required this.onDelete,
  });

  static const _reveal = 72.0;

  @override
  State<_SwipeTile> createState() => _SwipeTileState();
}

class _SwipeTileState extends State<_SwipeTile> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  double _start = 0;

  bool get _open => _c.value > 0.5;

  @override
  void didUpdateWidget(covariant _SwipeTile old) {
    super.didUpdateWidget(old);
    if (!widget.enabled && _c.value > 0) _c.animateTo(0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _onDragStart(_) => _start = _c.value * _SwipeTile._reveal;

  /// 累计手指位移：往左滑打开，往右滑收回
  void _onDragUpdate(DragUpdateDetails d) {
    if (!widget.enabled) return;
    _start -= d.delta.dx;
    _c.value = (_start / _SwipeTile._reveal).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    // 左甩直接开、右甩直接收，慢速松手按滑过一半为准
    final open = v < -300 ? true : v > 300 ? false : _c.value > 0.5;
    _c.animateTo(open ? 1 : 0, curve: Curves.easeOut);
  }

  void _close() => _c.animateTo(0, curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.centerRight,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 8, bottom: 10),
          child: Material(
            color: const Color(0xFFD32F2F),
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () async {
                await widget.onDelete();
                if (mounted) _close();
              },
              child: const SizedBox(width: 44, height: 44, child: Icon(Icons.delete_outline, color: Colors.white, size: 22)),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _c,
          builder: (_, _) => Transform.translate(
            offset: Offset(-_SwipeTile._reveal * _c.value, 0),
            child: GestureDetector(
              onHorizontalDragStart: widget.enabled ? _onDragStart : null,
              onHorizontalDragUpdate: widget.enabled ? _onDragUpdate : null,
              onHorizontalDragEnd: widget.enabled ? _onDragEnd : null,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _open ? _close() : widget.onTap(),
                onLongPress: widget.onLongPress,
                child: widget.child,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SkeletonList extends StatefulWidget {
  const _SkeletonList();

  @override
  State<_SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<_SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Column(
          children: [
            for (var i = 0; i < 4; i++) ...[
              _SkeletonCard(t: _c.value),
              const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  final double t;
  const _SkeletonCard({required this.t});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE6E6E6);
    final highlight = isDark ? const Color(0xFF3A3A3A) : const Color(0xFFF5F5F5);
    return Container(
      height: 76,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          begin: Alignment(-1.5 + 3 * t, 0),
          end: Alignment(-0.5 + 3 * t, 0),
          colors: [base, highlight, base],
        ),
      ),
    );
  }
}
