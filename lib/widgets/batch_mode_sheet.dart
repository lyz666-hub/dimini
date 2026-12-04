import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import '../providers/settings_state.dart';

class BatchModeSheet extends StatelessWidget {
  const BatchModeSheet({super.key, required this.count});

  final int count;

  static Future<String?> show(BuildContext context, int count) => showModalBottomSheet<String>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        builder: (_) => BatchModeSheet(count: count),
      );

  @override
  Widget build(BuildContext context) {
    final fmt = settings.archiveFormat.toUpperCase();
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          color: const Color(0x8C000000),
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$count 个文件怎么压缩？',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 6),
              const Text('可以每个文件单独处理，也可以合成一个压缩包',
                  style: TextStyle(fontSize: 13, color: Colors.white60)),
              const SizedBox(height: 20),
              _Option(
                icon: Icons.library_books_outlined,
                title: '打包成一个 $fmt',
                desc: '所有文件原样放进 $fmt 压缩包，只得到 1 个文件',
                onTap: () => Navigator.pop(context, 'zip'),
              ),
              const SizedBox(height: 12),
              _Option(
                icon: Icons.compress_outlined,
                title: '逐个压缩',
                desc: '每个文件按自己的格式压缩，得到 $count 个结果',
                onTap: () => Navigator.pop(context, 'each'),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  final IconData icon;
  final String title;
  final String desc;
  final VoidCallback onTap;
  const _Option({required this.icon, required this.title, required this.desc, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: const Color(0xFF4CC38A), size: 28),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                    const SizedBox(height: 4),
                    Text(desc, style: const TextStyle(fontSize: 12, color: Colors.white60)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}
