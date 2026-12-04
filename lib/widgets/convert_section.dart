import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';
import '../services/convert_service.dart';

class ConvertSection extends StatelessWidget {
  final void Function(ConvertTarget target) onTap;
  const ConvertSection({super.key, required this.onTap});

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
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    final card = (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8);
    final tile = (isDark ? Colors.black : Colors.white).withValues(alpha: isDark ? 0.3 : 0.75);

    Widget group(String title, List<String> ids) {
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
              for (final t in targets)
                Material(
                  color: tile,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onTap(t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(_icons[t.id], size: 22, color: brand),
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
            ],
          ),
        ],
      );
    }

    return Container(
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
          const SizedBox(height: 14),
          for (var i = 0; i < _groups.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            group(_groups[i].$1, _groups[i].$2),
          ],
        ],
      ),
    );
  }
}
