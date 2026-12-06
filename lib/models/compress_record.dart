import '../services/compress_service.dart';

class CompressRecord {
  final String id;
  final String fileName;
  final String type;
  final String outputPath;
  final int originalSize;
  final int compressedSize;
  final double ratio;
  final DateTime createdAt;

  CompressRecord({
    String? id,
    required this.fileName,
    required this.type,
    required this.outputPath,
    required this.originalSize,
    required this.compressedSize,
    required this.ratio,
    required this.createdAt,
  }) : id = id ?? _makeId(type, outputPath, createdAt);

  /// 每条记录的稳定标识。
  ///
  /// 不能用 outputPath 当 key：同一个文件反复转换会得到同一个输出文件名，
  /// 用路径去重会把"另一次转换"当成重复项丢掉，用户看到的就是"历史记录丢了"。
  static String _makeId(String type, String outputPath, DateTime createdAt) =>
      '$type|$outputPath|${createdAt.millisecondsSinceEpoch}';

  double get savedRatio =>
      originalSize == 0 ? 0 : 1 - compressedSize / originalSize;

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'type': type,
        'outputPath': outputPath,
        'originalSize': originalSize,
        'compressedSize': compressedSize,
        'ratio': ratio,
        'createdAt': createdAt.toIso8601String(),
      };

  /// 容错解析：历史文件里可能有旧版本写下的、字段不完整或类型不一致的记录，
  /// 单条坏记录不能连累整个列表（以前一抛异常就会把全部历史当成空，下一次保存
  /// 还会把磁盘上的历史文件覆盖掉，这就是"记录丢失、刷新也不显示"的根因）。
  static CompressRecord? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    try {
      final type = raw['type'] is String ? raw['type'] as String : 'document';
      final outputPath = raw['outputPath'] is String ? raw['outputPath'] as String : '';
      if (outputPath.isEmpty) return null;
      final fileName = raw['fileName'] is String
          ? raw['fileName'] as String
          : outputPath.split('/').last;
      final original = _toInt(raw['originalSize']);
      final compressed = _toInt(raw['compressedSize']);
      final ratio = raw['ratio'] is num ? (raw['ratio'] as num).toDouble() : 1.0;
      final created = DateTime.tryParse('${raw['createdAt']}') ?? DateTime.now();
      final id = raw['id'] is String && (raw['id'] as String).isNotEmpty
          ? raw['id'] as String
          : _makeId(type, outputPath, created);
      return CompressRecord(
        id: id,
        fileName: fileName,
        type: type,
        outputPath: outputPath,
        originalSize: original,
        compressedSize: compressed,
        ratio: ratio,
        createdAt: created,
      );
    } catch (_) {
      return null;
    }
  }

  factory CompressRecord.fromJson(Map<String, dynamic> j) =>
      tryParse(j)!;

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.round();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }
}

String formatSize(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}

String fileType(String name) {
  final e = name.split('.').last.toLowerCase();
  if (CompressService.imageExts.contains(e)) return 'image';
  if (CompressService.videoExts.contains(e)) return 'video';
  if (CompressService.audioExts.contains(e)) return 'audio';
  return 'document';
}

String typeLabel(String type) => const {
      'image': '图片',
      'video': '视频',
      'audio': '音频',
      'document': '文档',
      'zip': '压缩包',
      '7z': '压缩包',
      'convert': '转换',
      'unzip': '解压',
    }[type] ??
    '文件';
