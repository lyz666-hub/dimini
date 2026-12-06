import 'package:material_ui/material_ui.dart';

/// 品牌字标。
///
/// 新 Logo 是手写体图片，这里按 alpha 着色（[BlendMode.srcIn]），颜色由调用方
/// 传入，深浅色主题各自取自己的绿，视觉高度与原来的 36px 文字 Logo 一致。
class DiminiLogo extends StatelessWidget {
  const DiminiLogo({super.key, this.height = 36, this.color});

  static const asset = 'assets/images/logo_dimini.png';

  /// 图片原始宽高比（1175×355，已按墨迹紧裁，四周无透明边），布局需要提前算宽度时用。
  ///
  /// 注意：之前一版留了右侧 496px 透明边却又按 4.707 参与居中计算，导致启动页字标
  /// 视觉上整体偏左；现在资源已紧裁，比例也必须同步成 3.31。
  static const aspect = 3.310;

  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // 必须给出显式的宽高盒子：只传 height 时 Image 在松约束下会按图片原始尺寸
    // 撑到父级可用宽度，启动页/标题栏都会变成超大且被裁切。
    return SizedBox(
      width: height * aspect,
      height: height,
      child: Image.asset(
        asset,
        fit: BoxFit.contain,
        color: color,
        colorBlendMode: color == null ? null : BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'Dimini',
      ),
    );
  }
}
