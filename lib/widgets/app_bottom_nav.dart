import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

class NavTab {
  final String label;
  final String icon;
  const NavTab(this.label, this.icon);
}

class AppBottomNav extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  const AppBottomNav({super.key, required this.index, required this.onTap});

  static const tabs = [
    NavTab('主页', 'assets/icons/nav_home.svg'),
    NavTab('历史', 'assets/icons/nav_history.svg'),
    NavTab('设置', 'assets/icons/nav_settings.svg'),
  ];

  static const _height = 64.0;
  static const _lineWidth = 28.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Colors.black87;
    final fgMuted = isDark ? Colors.white60 : Colors.black45;

    return Container(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: _height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth / tabs.length;
              return Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: Container(height: 1, color: fg.withValues(alpha: 0.08)),
                  ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeInOutCubic,
                    left: w * index + (w - _lineWidth) / 2,
                    top: 0,
                    child: Container(width: _lineWidth, height: 3, color: fg),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onTap(i),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SvgPicture.asset(
                                  tabs[i].icon,
                                  width: 24,
                                  height: 24,
                                  colorFilter: ColorFilter.mode(
                                    index == i ? fg : fgMuted,
                                    BlendMode.srcIn,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  tabs[i].label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: index == i ? fg : fgMuted,
                                    fontWeight: index == i ? FontWeight.w600 : FontWeight.w400,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
