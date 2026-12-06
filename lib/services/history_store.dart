import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/compress_record.dart';

/// 历史记录读写。
///
/// 三个原则（都是"记录丢失"事故换来的）：
/// 1. 单条记录解析失败只跳过这一条，不把整个列表判空；
/// 2. 写盘走临时文件 + rename，避免写一半崩掉留下坏文件；
/// 3. 去重按 [CompressRecord.id]，不能按 outputPath —— 同名输出的不同转换是
///    不同的事件，按路径去重会静默吞掉记录。
class HistoryStore {
  HistoryStore();

  String _path = '';

  Future<void> init() async {
    final doc = await getApplicationDocumentsDirectory();
    _path = p.join(doc.path, 'history.json');
  }

  String get path => _path;

  List<CompressRecord> load() {
    if (_path.isEmpty) return [];
    final f = File(_path);
    if (!f.existsSync()) return [];
    String text;
    try {
      text = f.readAsStringSync();
    } catch (_) {
      return [];
    }
    if (text.trim().isEmpty) return [];
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      _keepBrokenCopy(f);
      return [];
    }
    if (decoded is! List) {
      _keepBrokenCopy(f);
      return [];
    }
    final out = <CompressRecord>[];
    for (final raw in decoded) {
      final record = CompressRecord.tryParse(raw);
      if (record != null) out.add(record);
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  /// 文件解析不出来时不要直接丢弃：留一份 .bad 备份，方便以后排查。
  void _keepBrokenCopy(File f) {
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      f.renameSync('${f.path}.bad-$stamp');
    } catch (_) {}
  }

  Future<void> save(List<CompressRecord> records) async {
    if (_path.isEmpty) return;
    final tmp = File('$_path.tmp');
    try {
      await tmp.writeAsString(
        jsonEncode(records.map((e) => e.toJson()).toList()),
        flush: true,
      );
      await tmp.rename(_path);
    } catch (_) {
      // 写失败不影响内存里的列表，下次再试
    }
  }
}
