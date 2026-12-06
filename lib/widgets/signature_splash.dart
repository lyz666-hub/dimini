import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';
import 'dimini_logo.dart';

/// 启动页：字标从小弹出 → 扫光 → 收缩并飞向左上角，最后交给常驻 Logo。
///
/// 动画时间线保持不变（0.02–0.16 弹出、0.3–0.56 扫光、0.58–0.82 收缩移动、
/// 0.82 起背景淡出、0.9 起字标淡出）。字标由原来的 Xingkai 文字换成图片 Logo，
/// 高宽比改用 [DiminiLogo.aspect] 预先算，避免依赖 TextPainter 布局。
class SignatureSplash extends StatefulWidget {
  final VoidCallback onFinished;
  final VoidCallback onShrinkStarted;
  const SignatureSplash({super.key, required this.onFinished, required this.onShrinkStarted});

  @override
  State<SignatureSplash> createState() => _SignatureSplashState();
}

class _SignatureSplashState extends State<SignatureSplash> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..forward();

  static const _bigSize = 96.0;
  static const _smallSize = 27.0;

  /// 图片字标是 4.668:1 的横幅，按高度 96 会横到屏幕外，弹出阶段改为按屏宽取
  /// 高度的上限（最多占屏宽 70%），最终仍收缩到标题栏的 27。
  static double _bigHeightFor(double screenWidth) =>
      math.min(_bigSize, screenWidth * 0.70 / DiminiLogo.aspect);

  bool _shrinkNotified = false;
  bool _finishScheduled = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        if (t >= 0.58 && !_shrinkNotified) {
          _shrinkNotified = true;
          widget.onShrinkStarted();
        }
        if (t >= 1 && !_finishScheduled) {
          _finishScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.onFinished());
        }

        final sweep = ((t - 0.3) / 0.26).clamp(0.0, 1.0);
        final move = Curves.easeInOutCubic.transform(((t - 0.58) / 0.24).clamp(0.0, 1.0));
        final bgFade = ((t - 0.82) / 0.18).clamp(0.0, 1.0);
        final textFade = ((t - 0.9) / 0.1).clamp(0.0, 1.0);

        final size = MediaQuery.sizeOf(context);
        final padTop = MediaQuery.paddingOf(context).top;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final color = isDark ? DiminiColors.greenLight : DiminiColors.green;

        final logoHeight = lerpDouble(_bigHeightFor(size.width), _smallSize, move)!;
        final logoWidth = logoHeight * DiminiLogo.aspect;
        final bigLeft = (size.width - logoWidth) / 2;
        final bigTop = (size.height - logoHeight) / 2;
        final left = lerpDouble(bigLeft, 18, move)!;
        final top = lerpDouble(bigTop, padTop + 8, move)!;

        return IgnorePointer(
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 1 - bgFade),
                ),
              ),
              Positioned(
                left: left,
                top: top,
                child: Opacity(
                  opacity: 1 - textFade,
                  child: _Mark(t: t, sweep: sweep, height: logoHeight, color: color),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Mark extends StatelessWidget {
  final double t;
  final double sweep;
  final double height;
  final Color color;
  const _Mark({required this.t, required this.sweep, required this.height, required this.color});

  @override
  Widget build(BuildContext context) {
    final p = ((t - 0.02) / 0.14).clamp(0.0, 1.0);
    final pop = Curves.easeOutBack.transform(p);
    final base = Opacity(
      opacity: p <= 0 ? 0 : Curves.easeOut.transform(p),
      child: Transform.translate(
        offset: Offset(0, (1 - pop) * 18),
        child: Transform.scale(
          scale: 0.4 + 0.6 * pop,
          child: DiminiLogo(height: height, color: color),
        ),
      ),
    );
    if (sweep <= 0 || sweep >= 1) return base;
    final pos = -0.6 + 2.2 * Curves.easeInOut.transform(sweep);
    return Stack(
      children: [
        base,
        ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            stops: [(pos - 0.25).clamp(0.0, 1.0), pos.clamp(0.0, 1.0), (pos + 0.25).clamp(0.0, 1.0)],
            colors: const [Colors.transparent, Colors.white, Colors.transparent],
          ).createShader(rect),
          child: DiminiLogo(height: height, color: Colors.white),
        ),
      ],
    );
  }
}
