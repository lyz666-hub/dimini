import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../widgets/brand_header.dart';

/// 多张图转 PDF 前的排序页：每行一张图 + 文件名，右侧圆圈显示序号；可全部清除后手动点选排序
class ImageOrderPage extends StatefulWidget {
  final List<String> paths;
  const ImageOrderPage({super.key, required this.paths});

  @override
  State<ImageOrderPage> createState() => _ImageOrderPageState();
}

class _ImageOrderPageState extends State<ImageOrderPage> {
  late final List<String> _paths = List.from(widget.paths);
  final Map<String, int> _order = {};

  @override
  void initState() {
    super.initState();
    _reset();
  }

  void _reset() {
    _order.clear();
    for (var i = 0; i < _paths.length; i++) {
      _order[_paths[i]] = i + 1;
    }
  }

  void _tap(String path) => setState(() {
        if (_order.containsKey(path)) {
          _order.remove(path);
        } else {
          _order[path] = _order.length + 1;
        }
      });

  List<String> _sorted() {
    final numbered = _paths.where(_order.containsKey).toList();
    numbered.sort((a, b) => _order[a]!.compareTo(_order[b]!));
    return numbered;
  }

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = isDark ? const Color(0xFF4CC38A) : const Color(0xFF067945);
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 18, 0),
              child: Row(
                children: [
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_ios_new, size: 20)),
                  const Expanded(child: BrandHeader(subtitle: '调整图片顺序')),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
              child: Text('按序号从上到下合成 PDF。点一行可以取消，再按想要的顺序依次点选；没点到的图片不会放进 PDF。',
                  style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.55))),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(_order.clear),
                    icon: const Icon(Icons.clear_all, size: 18),
                    label: const Text('全部清除'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () => setState(_reset),
                    icon: const Icon(Icons.replay, size: 18),
                    label: const Text('恢复默认'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                itemCount: _paths.length,
                itemBuilder: (_, i) {
                  final path = _paths[i];
                  final n = _order[path];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _tap(path),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.file(File(path), width: 56, height: 56, fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(width: 56, height: 56, color: fg.withValues(alpha: 0.1),
                                      child: const Icon(Icons.image_not_supported_outlined))),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(p.basename(path), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: n == null ? Colors.transparent : brand,
                                border: Border.all(color: n == null ? fg.withValues(alpha: 0.3) : brand),
                              ),
                              child: Center(child: Text(n == null ? '' : '$n', style: TextStyle(fontSize: 13, color: n == null ? fg.withValues(alpha: 0.4) : Colors.white))),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: _order.isEmpty ? null : () => Navigator.pop(context, _sorted()),
                  child: Text('按此顺序生成 PDF（${_order.length} 张）', style: const TextStyle(fontSize: 16)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
