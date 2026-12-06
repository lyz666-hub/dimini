import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';
import '../services/convert_service.dart';

/// 格式转换模块。
///
/// 拖动交互的两个要点（真机上容易踩）：
/// 1. 拖放命中区要比卡片本身大：整块"格式转换"区域都是一个 [DragTarget]，
///    松手时按指针离哪张卡片最近来判定目标，手指歪一点也能成功。
/// 2. 拖动过程中高亮"将要命中的卡片"，给用户明确反馈。
class ConvertSection extends StatefulWidget {
  final void Function(ConvertTarget target) onTap;

  /// 长按文件卡片拖到本区域时触发；[path] 就是被拖的文件。
  final void Function(ConvertTarget target, String path)? onDropFile;

  /// 拖动中指针的全局坐标（主页维护），用来实时算"离哪张卡片最近"。
  final ValueListenable<Offset?>? dragPosition;

  const ConvertSection({super.key, required this.onTap, this.onDropFile, this.dragPosition});

  /// 这个目标能不能吃这个文件（按扩展名判断）。
  static bool accepts(ConvertTarget target, String path) {
    final i = path.lastIndexOf('.');
    if (i < 0 || i == path.length - 1) return false;
    final ext = path.substring(i + 1).toLowerCase();
    return target.accept.contains(ext);
  }

  static const _icons = {
    'pdf_to_docx': Icons.description_outlined,
    'docx_to_pdf': Icons.picture_as_pdf_outlined,
    'pdf_to_pptx': Icons.slideshow_outlined,
    'pptx_to_pdf': Icons.picture_as_pdf_outlined,
    'pdf_to_xlsx': Icons.table_chart_outlined,
    'xlsx_to_pdf': Icons.picture_as_pdf_outlined,
    'images_to_pdf': Icons.collections_outlined,
    'image_format': Icons.image_outlined,
    'video_to_mp4': Icons.movie_outlined,
    'audio_to_mp3': Icons.audiotrack_outlined,
  };

  static const _groups = [
    ('PDF 与 Office 互转', ['pdf_to_docx', 'docx_to_pdf', 'pdf_to_pptx', 'pptx_to_pdf', 'pdf_to_xlsx', 'xlsx_to_pdf']),
    ('图片', ['images_to_pdf', 'image_format']),
    ('音视频', ['video_to_mp4', 'audio_to_mp3']),
  ];

  @override
  State<ConvertSection> createState() => _ConvertSectionState();
}

class _ConvertSectionState extends State<ConvertSection> {
  /// 每张卡片的 key：用来把"指针坐标"换算成"离哪张卡片最近"。
  final Map<String, GlobalKey> _keys = {};

  GlobalKey _keyOf(String id) => _keys.putIfAbsent(id, GlobalKey.new);

  /// 指针 → 最近的、且能吃这个文件的卡片。指针还在区域外时返回 null。
  ConvertTarget? _nearest(String path, Offset? pointer) {
    if (pointer == null) return null;
    ConvertTarget? best;
    var bestDistance = double.infinity;
    for (final t in ConvertTargets.all) {
      if (!ConvertSection.accepts(t, path)) continue;
      final ctx = _keys[t.id]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final origin = box.localToGlobal(Offset.zero);
      final rect = origin & box.size;
      // 在卡片内部距离为 0，外部按到矩形边缘的距离算
      final dx = pointer.dx < rect.left ? rect.left - pointer.dx : (pointer.dx > rect.right ? pointer.dx - rect.right : 0.0);
      final dy = pointer.dy < rect.top ? rect.top - pointer.dy : (pointer.dy > rect.bottom ? pointer.dy - rect.bottom : 0.0);
      final d = dx * dx + dy * dy;
      if (d < bestDistance) {
        bestDistance = d;
        best = t;
      }
    }
    if (best == null) return null;
    // 离得太远就不算（比如只是从模块旁边划过）
    return bestDistance <= 260 * 260 ? best : null;
  }

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    final card = (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8);
    final tile = (isDark ? Colors.black : Colors.white).withValues(alpha: isDark ? 0.3 : 0.75);

    Widget group(String title, List<String> ids, Offset? pointer, String? draggedPath) {
      final targets = ids.map(ConvertTargets.byId).toList();
      final columns = targets.length == 2 ? 2 : 3;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5))),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: columns,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: columns == 2 ? 2.6 : 1.55,
            children: [
              for (final t in targets) _tile(t, fg, brand, tile, pointer, draggedPath),
            ],
          ),
        ],
      );
    }

    Widget content(Offset? pointer, String? draggedPath) {
      final hovered = draggedPath == null ? null : _nearest(draggedPath, pointer);
      return Container(
        key: ValueKey('convert-section'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('格式转换', style: TextStyle(fontSize: 18, color: fg.withValues(alpha: 0.8))),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('本地完成，输出纯正 .docx / .pdf',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5))),
                ),
              ],
            ),
            if (widget.onDropFile != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Icon(Icons.drag_indicator, size: 14, color: brand.withValues(alpha: 0.8)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        draggedPath == null
                            ? '长按上面的文件卡片，拖到下面任意位置松手即可转换'
                            : (hovered == null ? '拖到这里松手即可转换' : '松手转换成 ${hovered.label}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: draggedPath == null ? fg.withValues(alpha: 0.45) : brand),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            for (var i = 0; i < ConvertSection._groups.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              group(ConvertSection._groups[i].$1, ConvertSection._groups[i].$2, pointer, draggedPath),
            ],
            if (draggedPath != null && hovered != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('松手即可把文件转换成 ${hovered.label}',
                    style: TextStyle(fontSize: 12, color: brand, fontWeight: FontWeight.w600)),
              ),
          ],
        ),
      );
    }

    // 整块区域都是拖放目标：手指/指针只要落在模块内，就按"最近卡片"处理。
    if (widget.onDropFile == null) return content(null, null);

    return LayoutBuilder(
      builder: (context, box) {
        Widget? target;
        return DragTarget<String>(
          onWillAcceptWithDetails: (d) {
            final t = _nearest(d.data, widget.dragPosition?.value ?? d.offset);
            // d.offset 是拖动内容的左上角，先用它兜底，真正判定在 onMove / onAccept
            return t != null || widget.dragPosition?.value != null;
          },
          onMove: (_) => setState(() {}),
          onLeave: (_) => setState(() {}),
          onAcceptWithDetails: (d) {
            final pointer = widget.dragPosition?.value ?? d.offset;
            final t = _nearest(d.data, pointer);
            if (t != null) widget.onDropFile!.call(t, d.data);
          },
          builder: (context, candidate, rejected) {
            // 拖动中的指针位置由主页实时推过来，用它驱动高亮和命中判定
            if (widget.dragPosition case final notifier?) {
              return ValueListenableBuilder<Offset?>(
                valueListenable: notifier,
                builder: (context, pointer, _) {
                  final path = candidate.isNotEmpty ? candidate.first : null;
                  target = content(pointer, path);
                  return target!;
                },
              );
            }
            final path = candidate.isNotEmpty ? candidate.first : null;
            return content(null, path);
          },
        );
      },
    );
  }

  Widget _tile(ConvertTarget t, Color fg, Color brand, Color tile, Offset? pointer, String? draggedPath) {
    final hovered = draggedPath != null && _nearest(draggedPath, pointer)?.id == t.id;
    final acceptable = draggedPath != null && ConvertSection.accepts(t, draggedPath);
    final key = _keyOf(t.id);

    return DragTarget<String>(
      key: key,
      // 卡片自己的拖放目标也要放宽：允许轻微出界，命中判定仍以"最近卡片"为准
      onWillAcceptWithDetails: (d) => ConvertSection.accepts(t, d.data),
      onAcceptWithDetails: (d) => widget.onDropFile?.call(t, d.data),
      onMove: (_) {},
      builder: (_, candidate, _) {
        final hot = hovered || (acceptable && candidate.isNotEmpty && candidate.first != null && ConvertSection.accepts(t, candidate.first!));
        return Material(
          color: hot ? brand.withValues(alpha: 0.18) : tile,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => widget.onTap(t),
            child: Container(
              decoration: hot
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: brand, width: 1.5),
                    )
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(ConvertSection._icons[t.id], size: 22, color: acceptable ? brand : brand.withValues(alpha: 0.85)),
                    const SizedBox(height: 6),
                    Text(t.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.85))),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
