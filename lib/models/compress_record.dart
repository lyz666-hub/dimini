import '../services/compress_service.dart';

class CompressRecord {
  final String fileName;
  final String type;
  final String outputPath;
  final int originalSize;
  final int compressedSize;
  final double ratio;
  final DateTime createdAt;

  CompressRecord({
    required this.fileName,
    required this.type,
    required this.outputPath,
    required this.originalSize,
    required this.compressedSize,
    required this.ratio,
    required this.createdAt,
  });

  double get savedRatio =>
      originalSize == 0 ? 0 : 1 - compressedSize / originalSize;

  Map<String, dynamic> toJson() => {
        'fileName': fileName,
        'type': type,
        'outputPath': outputPath,
        'originalSize': originalSize,
        'compressedSize': compressedSize,
        'ratio': ratio,
        'createdAt': createdAt.toIso8601String(),
      };

  factory CompressRecord.fromJson(Map<String, dynamic> j) => CompressRecord(
        fileName: j['fileName'],
        type: j['type'],
        outputPath: j['outputPath'],
        originalSize: j['originalSize'],
        compressedSize: j['compressedSize'],
        ratio: (j['ratio'] as num).toDouble(),
        createdAt: DateTime.parse(j['createdAt']),
      );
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
    }[type] ??
    '文件';
