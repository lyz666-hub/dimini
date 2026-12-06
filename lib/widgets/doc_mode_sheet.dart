import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

class DocModeSheet extends StatelessWidget {
  const DocModeSheet({super.key});

  static Future<String?> show(BuildContext context) => showModalBottomSheet<String>(
        context: context,
        // 内容高度由自身决定（isScrollControlled），避免被 9/16 屏高裁切后
        // 首行卡片画在可见区外、点不到。
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        builder: (_) => const DocModeSheet(),
      );

  @override
  Widget build(BuildContext context) {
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
              const Text('文档压缩方式',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 6),
              const Text('检测到 PDF / Word 等文档，请选择处理方式',
                  style: TextStyle(fontSize: 13, color: Colors.white60)),
              const SizedBox(height: 20),
              _Option(
                icon: Icons.folder_zip_outlined,
                title: '打包 ZIP',
                desc: '不改变文件本身，整个文档压成一个 .zip，什么格式都能用',
                onTap: () => Navigator.pop(context, 'zip'),
              ),
              const SizedBox(height: 12),
              _Option(
                icon: Icons.compress_outlined,
                title: '压缩内容',
                desc: '重写 PDF 内部图片 / 重新打包 docx，文件格式不变，直接可用',
                onTap: () => Navigator.pop(context, 'content'),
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
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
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
      ),
    );
  }
}
