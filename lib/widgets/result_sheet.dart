import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import '../models/compress_record.dart';

class ResultSheet extends StatelessWidget {
  final int original;
  final int compressed;
  final VoidCallback onShare;
  final VoidCallback onSave;
  final VoidCallback onClose;
  const ResultSheet({
    super.key,
    required this.original,
    required this.compressed,
    required this.onShare,
    required this.onSave,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final saved = original == 0 ? 0.0 : (1 - compressed / original) * 100;
    final outline = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: const BorderSide(color: Colors.white38),
      padding: const EdgeInsets.symmetric(vertical: 16),
    );
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          color: const Color(0x8C000000),
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('压缩完成', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatSize(original), style: const TextStyle(fontSize: 16, color: Colors.white60)),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Text('→', style: TextStyle(fontSize: 18, color: Colors.white60)),
                  ),
                  Text(formatSize(compressed),
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Color(0xFF4CC38A))),
                ],
              ),
              const SizedBox(height: 8),
              Text('节省 ${saved.toStringAsFixed(0)}%', style: const TextStyle(fontSize: 14, color: Colors.white70)),
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF067945),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  onPressed: onSave,
                  icon: const Icon(Icons.download_done_outlined, size: 20),
                  label: const Text('保存到手机'),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: outline,
                      onPressed: onClose,
                      child: const Text('完成'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      style: outline,
                      onPressed: onShare,
                      child: const Text('分享'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
