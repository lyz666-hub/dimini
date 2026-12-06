import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// 从 PDFBox（Android 原生通道）拿每页真实尺寸。
///
/// 预览页需要提前知道"这一页占多高"，否则占位高度和图片高度不一致，
/// ListView 的滚动范围会在加载过程中反复变化，滑到底就会跳。
class PdfPageSizes {
  static const channel = MethodChannel('dimini/pdfpos');

  /// 返回每页的宽高比（width / height）；失败返回空表，调用方用 A4 兜底。
  static Future<List<double>> ratios(String path) async {
    try {
      final Map? res = await channel.invokeMethod('sizes', {'path': path});
      final sizes = res?['sizes'] as List?;
      if (sizes == null) return const [];
      return sizes
          .map((e) {
            final m = e as Map;
            final w = (m['w'] as num).toDouble();
            final h = (m['h'] as num).toDouble();
            return h == 0 ? 0.7071 : w / h;
          })
          .toList();
    } catch (_) {
      // 通道不可用（例如 iOS / 单元测试）时静默退化为 A4。
      return const [];
    }
  }

  /// A4 的宽高比，作为兜底。
  static const a4 = 210 / 297;

  /// 文件在当前屏幕上按宽度铺满时的高度。
  static double heightFor(BuildContext context, double ratio) {
    final width = MediaQuery.of(context).size.width - 24; // 左右各 12 的 padding
    final r = ratio <= 0 ? a4 : ratio;
    return width / r + 12; // 底部间距
  }
}
