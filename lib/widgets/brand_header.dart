import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';

/// 左上角品牌字 + 小号副标题，主页 / 历史 / 设置共用
class BrandHeader extends StatelessWidget {
  final String subtitle;
  final List<Widget>? actions;
  const BrandHeader({super.key, required this.subtitle, this.actions});

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? DiminiColors.greenLight : DiminiColors.green;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Dimini', style: TextStyle(fontFamily: 'MaShanZheng', fontSize: 36, color: brand, height: 1)),
            const SizedBox(height: 6),
            Text(subtitle, style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.55), letterSpacing: 1)),
          ],
        ),
        const Spacer(),
        ...?actions,
      ],
    );
  }
}
