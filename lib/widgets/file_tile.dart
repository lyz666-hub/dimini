import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';
import '../models/compress_record.dart';
import '../providers/compress_state.dart';

class FileTile extends StatelessWidget {
  final PickedFile file;
  final VoidCallback onRemove;
  final VoidCallback? onTap;

  /// 拖拽过程中的回调：主页用它做"拖到屏幕边缘自动滚动"和"拖到哪个模块"的命中判断。
  final VoidCallback? onDragStart;
  final void Function(Offset globalPosition)? onDragUpdate;
  final VoidCallback? onDragEnd;

  const FileTile({
    super.key,
    required this.file,
    required this.onRemove,
    this.onTap,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    final (icon, label) = switch (fileType(file.name)) {
      'image' => (Icons.image_outlined, '图片'),
      'video' => (Icons.movie_outlined, '视频'),
      'audio' => (Icons.audiotrack_outlined, '音频'),
      _ => (Icons.description_outlined, '文档'),
    };
    final card = Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: fg.withValues(alpha: 0.7)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
                Text('$label · ${formatSize(file.size)} · 点一下预览，长按可拖到下方转换',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.55))),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 20, color: fg.withValues(alpha: 0.5)),
            onPressed: onRemove,
          ),
        ],
      ),
    );

    // 长按拖拽：把这份文件拖到下方"格式转换"的某个卡片上，直接按那个目标转换。
    // 用 LongPress 而不是普通 Draggable，避免和"点一下预览"、列表滚动冲突。
    return LongPressDraggable<String>(
      data: file.path,
      // 让拖拽"小胶囊"跟着手指尖走：默认是按子组件左上角对齐，
      // 手指在卡片右下角拖时会看起来"甩不上去"，改成指针锚点更跟手。
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: onDragStart,
      onDragEnd: (_) => onDragEnd?.call(),
      onDraggableCanceled: (_, _) => onDragEnd?.call(),
      onDragUpdate: (d) => onDragUpdate?.call(d.globalPosition),
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: brand,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: card),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: card,
      ),
    );
  }
}
