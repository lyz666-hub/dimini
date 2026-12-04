import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';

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
  static const _smallSize = 36.0;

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

        final fontSize = lerpDouble(_bigSize, _smallSize, move)!;
        final style = TextStyle(fontFamily: 'MaShanZheng', fontSize: fontSize, color: color, height: 1, letterSpacing: 0);
        final painter = TextPainter(
          text: TextSpan(text: 'Dimini', style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();

        final bigLeft = (size.width - painter.width) / 2;
        final bigTop = (size.height - painter.height) / 2;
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
                  child: _Word(t: t, sweep: sweep, style: style),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Word extends StatelessWidget {
  final double t;
  final double sweep;
  final TextStyle style;
  const _Word({required this.t, required this.sweep, required this.style});

  List<Widget> _letters(TextStyle s) => [
        for (var i = 0; i < 'Dimini'.length; i++) _Letter('Dimini'[i], t, i, s),
      ];

  @override
  Widget build(BuildContext context) {
    final base = Row(mainAxisSize: MainAxisSize.min, children: _letters(style));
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
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: _letters(style.copyWith(color: Colors.white)),
          ),
        ),
      ],
    );
  }
}

class _Letter extends StatelessWidget {
  final String ch;
  final double t;
  final int index;
  final TextStyle style;
  const _Letter(this.ch, this.t, this.index, this.style);

  @override
  Widget build(BuildContext context) {
    final start = 0.02 + index * 0.035;
    final p = ((t - start) / 0.14).clamp(0.0, 1.0);
    if (p <= 0) return Text(ch, style: style.copyWith(color: Colors.transparent));
    final pop = Curves.easeOutBack.transform(p);
    return Opacity(
      opacity: Curves.easeOut.transform(p),
      child: Transform.translate(
        offset: Offset(0, (1 - pop) * 18),
        child: Transform.scale(scale: 0.4 + 0.6 * pop, child: Text(ch, style: style)),
      ),
    );
  }
}
