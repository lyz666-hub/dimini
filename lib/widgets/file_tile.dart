import 'package:material_ui/material_ui.dart';
import '../models/compress_record.dart';
import '../providers/compress_state.dart';

class FileTile extends StatelessWidget {
  final PickedFile file;
  final VoidCallback onRemove;
  final VoidCallback? onTap;
  const FileTile({super.key, required this.file, required this.onRemove, this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (icon, label) = switch (fileType(file.name)) {
      'image' => (Icons.image_outlined, '图片'),
      'video' => (Icons.movie_outlined, '视频'),
      'audio' => (Icons.audiotrack_outlined, '音频'),
      _ => (Icons.description_outlined, '文档'),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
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
                Text('$label · ${formatSize(file.size)} · 点一下预览',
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
      ),
    );
  }
}
