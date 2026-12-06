import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';
import '../services/unzip_service.dart';

/// 主页最下面的"解压"模块。
///
/// 和"格式转换"一样支持长按拖入：整块区域都是拖放目标，命中判定按"文件扩展名
/// 是否是这个模块能解的压缩包"，拖动中给出高亮和"松手即可解压"的提示。
class UnzipSection extends StatelessWidget {
  final void Function() onPick;
  final void Function(String path)? onDropFile;
  final ValueListenable<Offset?>? dragPosition;

  const UnzipSection({super.key, required this.onPick, this.onDropFile, this.dragPosition});

  static bool accepts(String path) => UnzipService.supports(path);

  static final ValueNotifier<Offset?> _emptyPos = ValueNotifier<Offset?>(null);

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    final card = (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8);
    final tile = (isDark ? Colors.black : Colors.white).withValues(alpha: isDark ? 0.3 : 0.75);

    Widget body({required bool hot, required String? draggingName}) {
      return Container(
        decoration: BoxDecoration(
          color: hot ? brand.withValues(alpha: 0.12) : card,
          borderRadius: BorderRadius.circular(16),
          border: hot ? Border.all(color: brand, width: 1.5) : null,
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('解压压缩包', style: TextStyle(fontSize: 18, color: fg.withValues(alpha: 0.8))),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('本地解压，支持 zip / 7z / rar / tar / gz',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5))),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: tile,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: hot ? brand : fg.withValues(alpha: 0.12),
                  width: hot ? 1.5 : 1,
                ),
              ),
              child: Column(
                children: [
                  Icon(Icons.unarchive_outlined, size: 30, color: brand),
                  const SizedBox(height: 8),
                  Text(
                    hot ? '松手即可解压' : (draggingName == null ? '点一下选择压缩包，或长按上面的文件拖到这里' : '这个文件不是压缩包'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: hot ? brand : fg.withValues(alpha: 0.55)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.drag_indicator, size: 14, color: brand.withValues(alpha: 0.8)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text('解压后可单个/批量保存，也可以直接查看',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.45))),
                ),
                TextButton(onPressed: onPick, child: const Text('选择压缩包')),
              ],
            ),
          ],
        ),
      );
    }

    if (onDropFile == null) {
      return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onPick, child: body(hot: false, draggingName: null));
    }

    return ValueListenableBuilder<Offset?>(
      valueListenable: dragPosition ?? _emptyPos,
      builder: (context, _, _) {
        return DragTarget<String>(
          onWillAcceptWithDetails: (d) => accepts(d.data),
          onAcceptWithDetails: (d) => onDropFile!(d.data),
          builder: (context, candidate, rejected) {
            final path = candidate.isEmpty ? null : candidate.first;
            final hot = path != null && accepts(path);
            final name = path == null ? null : (hot ? path.split(RegExp(r'[/\\]')).last : path.split(RegExp(r'[/\\]')).last);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onPick,
              child: body(hot: hot, draggingName: name),
            );
          },
        );
      },
    );
  }
}
