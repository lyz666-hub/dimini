import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

/// 点上传图标后弹出：微信聊天文件 / QQ聊天文件 / 本地文件
class SourceSheet extends StatelessWidget {
  const SourceSheet({super.key});

  static Future<String?> show(BuildContext context) => showModalBottomSheet<String>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        builder: (_) => const SourceSheet(),
      );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glass = (isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF7F7F7)).withValues(alpha: 0.92);
    final fg = isDark ? Colors.white : Colors.black87;
    final muted = fg.withValues(alpha: 0.55);
    final brand = isDark ? const Color(0xFF4CC38A) : const Color(0xFF067945);
    Widget row(IconData icon, String title, String desc, String value) => Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => Navigator.pop(context, value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Row(
                children: [
                  Icon(icon, color: brand, size: 26),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: fg)),
                        const SizedBox(height: 2),
                        Text(desc, style: TextStyle(fontSize: 12, color: muted)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: fg.withValues(alpha: 0.35)),
                ],
              ),
            ),
          ),
        );
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          color: glass,
          padding: const EdgeInsets.fromLTRB(0, 20, 0, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 40, height: 4, decoration: BoxDecoration(color: fg.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(2))),
              const SizedBox(height: 14),
              row(Icons.chat_bubble_outline_rounded, '微信聊天文件', '读取微信接收的文件', 'wechat'),
              Divider(height: 1, color: fg.withValues(alpha: 0.08)),
              row(Icons.pets_outlined, 'QQ聊天文件', '读取 QQ 接收的文件', 'qq'),
              Divider(height: 1, color: fg.withValues(alpha: 0.08)),
              row(Icons.folder_open_outlined, '本地文件', '从手机存储 / 相册中选择', 'local'),
              Divider(height: 1, color: fg.withValues(alpha: 0.08)),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                  child: Text('取消', style: TextStyle(fontSize: 15, color: fg.withValues(alpha: 0.7))),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
