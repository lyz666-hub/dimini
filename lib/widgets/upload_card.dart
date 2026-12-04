import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

class UploadCard extends StatelessWidget {
  final VoidCallback onTap;
  const UploadCard({super.key, required this.onTap});

  static const _types = [
    'assets/icons/type_image.svg',
    'assets/icons/type_music.svg',
    'assets/icons/type_video.svg',
    'assets/icons/type_doc.svg',
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final caption = isDark ? Colors.white60 : Colors.black.withValues(alpha: 0.59);
    ColorFilter? tint() => isDark ? const ColorFilter.mode(Colors.white70, BlendMode.srcIn) : null;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 303,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(41),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: SvgPicture.asset('assets/icons/star.svg', width: 24, height: 24, colorFilter: tint()),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SvgPicture.asset('assets/icons/upload.svg', width: 58, height: 55, colorFilter: tint()),
                  const SizedBox(height: 44),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final t in _types)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: SvgPicture.asset(t, width: 16, height: 16, colorFilter: tint()),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '上传需要压缩的文件(jpg，png，mp3，mp4，pdf，doc，docx等)',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: caption),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
