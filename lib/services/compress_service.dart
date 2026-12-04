import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pzip/pzip.dart' as pz;
import '../models/compress_record.dart';

class CompressResult {
  final String outputPath;
  final int originalSize;
  final int compressedSize;
  CompressResult(this.outputPath, this.originalSize, this.compressedSize);
}

class CompressService {
  static const imageExts = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'avif', 'svg', 'psd', 'bmp', 'heic'];
  static const videoExts = ['mp4', 'mkv', 'mov', 'webm', 'avi', 'flv', 'wmv', 'm4v', '3gp', 'ts'];
  static const audioExts = ['wav', 'flac', 'alac', 'm4a', 'aac', 'mp3', 'opus', 'ogg'];
  static const docExts = ['doc', 'docx', 'pdf', 'xlsx', 'md', 'html', 'epub', 'pptx', 'ppt', 'txt'];

  String _q(String path) => '"${path.replaceAll('"', r'\"')}"';

  static String extOf(String path) => p.extension(path).toLowerCase().replaceFirst('.', '');

  /// 打包文件名后缀
  static String archiveExt(String format) => format == '7z' ? '.7z' : '.zip';

  Future<CompressResult> compress(
    String inputPath,
    String outputDir,
    double ratio,
    void Function(double progress) onProgress,
    void Function(String message) onLog, {
    String docMode = 'zip',
    int maxHeight = 720,
    String archiveFormat = 'zip',
  }) async {
    final name = p.basenameWithoutExtension(inputPath);
    final type = fileType(inputPath);
    final originalSize = await File(inputPath).length();
    onLog('开始: $name');
    final out = await switch (type) {
      'image' => _image(inputPath, outputDir, name, ratio, onProgress, onLog, archiveFormat),
      'video' => _video(inputPath, outputDir, name, ratio, onProgress, onLog, maxHeight),
      'audio' => _audio(inputPath, outputDir, name, ratio, onProgress, onLog),
      _ => docMode == 'content'
          ? _documentContent(inputPath, outputDir, name, ratio, onProgress, onLog, archiveFormat)
          : _packArchive([inputPath], outputDir, name, ratio, onProgress, onLog, archiveFormat),
    };
    final compressedSize = await File(out).length();
    onLog('完成: $name  ${formatSize(originalSize)} -> ${formatSize(compressedSize)}');
    return CompressResult(out, originalSize, compressedSize);
  }

  /// 多个文件打成一个 zip / 7z
  Future<CompressResult> compressAll(
    List<String> inputs,
    String outputDir,
    void Function(double progress) onProgress,
    void Function(String message) onLog,
    String archiveFormat,
  ) async {
    final first = p.basenameWithoutExtension(inputs.first);
    final name = '${first}_等${inputs.length}个文件';
    onLog('打包 ${inputs.length} 个文件为 ${archiveFormat.toUpperCase()}');
    final out = await _packArchive(inputs, outputDir, name, 1, onProgress, onLog, archiveFormat);
    final size = await File(out).length();
    var total = 0;
    for (final i in inputs) {
      total += await File(i).length();
    }
    onLog('完成: ${formatSize(total)} -> ${formatSize(size)}');
    return CompressResult(out, total, size);
  }

  // ---------------- 图片 ----------------

  Future<String> _image(String input, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog, String archiveFormat) async {
    final ext = extOf(input);
    if (ext == 'gif') {
      final out = p.join(dir, '${name}_dimini.gif');
      final s = math.sqrt(ratio.clamp(0.3, 1.0)).toStringAsFixed(3);
      final duration = await _durationMs(input);
      onLog('$name: GIF 动图按比例缩小画面');
      await _runFfmpeg(
          '-y -i ${_q(input)} -vf "scale=trunc(iw*$s/2)*2:-2" -loop 0 ${_q(out)}', duration, onProgress, onLog);
      onProgress(1);
      return out;
    }
    if (ext == 'avif') {
      final out = p.join(dir, '${name}_dimini.jpg');
      final q = (2 + 30 * (1 - ratio)).round().clamp(2, 31);
      final duration = await _durationMs(input);
      try {
        onLog('$name: AVIF 转为 JPG');
        await _runFfmpeg('-y -i ${_q(input)} -vf "scale=iw*${math.sqrt(ratio).toStringAsFixed(3)}:-2" -q:v $q ${_q(out)}',
            duration, onProgress, onLog);
        onProgress(1);
        return out;
      } catch (_) {
        onLog('$name: 当前设备无法解码 AVIF，改为 ${archiveFormat.toUpperCase()} 打包');
      }
      return _packArchive([input], dir, name, ratio, onProgress, onLog, archiveFormat);
    }
    if (ext == 'svg' || ext == 'psd' || ext == 'bmp' || ext == 'heic') {
      onLog('$name: .$ext 没有可用的重编码器，改为 ${archiveFormat.toUpperCase()} 打包（无损，体积会变小）');
      return _packArchive([input], dir, name, ratio, onProgress, onLog, archiveFormat);
    }
    final outExt = ext == 'png' ? 'png' : ext == 'webp' ? 'webp' : 'jpg';
    final out = p.join(dir, '${name}_dimini.$outExt');
    onProgress(0.3);
    final result = await FlutterImageCompress.compressAndGetFile(
      input,
      out,
      quality: (ratio * 100).round().clamp(10, 100),
      format: outExt == 'png'
          ? CompressFormat.png
          : outExt == 'webp'
              ? CompressFormat.webp
              : CompressFormat.jpeg,
      minWidth: 1280,
      minHeight: 1280,
    );
    if (result == null) throw Exception('图片压缩失败');
    onProgress(1);
    return out;
  }

  // ---------------- 视频 ----------------

  Future<String> _video(String input, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog, int maxHeight) async {
    final ext = extOf(input);
    final out = p.join(dir, '${name}_dimini.mp4');
    if (ext != 'mp4') onLog('$name: .$ext 视频将转为 MP4（H.264）');
    final duration = await _durationMs(input);
    final scale = (ratio <= 0 ? 0.6 : ratio).clamp(0.3, 1.0);
    final s = math.sqrt(scale).toStringAsFixed(3);
    final crf = (23 + 14 * (1 - ratio)).round().clamp(23, 37);
    final cmd =
        "-y -i ${_q(input)} -vf \"scale=-2:'min(trunc(ih*$s/2)*2,$maxHeight)'\" -c:v libx264 -crf $crf -preset ultrafast -c:a aac -b:a 128k -sn -dn -movflags +faststart ${_q(out)}";
    await _runFfmpeg(cmd, duration, onProgress, onLog);
    return out;
  }

  // ---------------- 音频 ----------------

  Future<String> _audio(String input, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog) async {
    final ext = extOf(input);
    final duration = await _durationMs(input);
    final kbps = (320 * ratio).round().clamp(64, 320);
    String out;
    String codec;
    if (ext == 'wav' || ext == 'flac' || ext == 'alac') {
      out = p.join(dir, '${name}_dimini.mp3');
      codec = '-c:a libmp3lame -b:a ${kbps}k';
      onLog('$name: .$ext 是无损格式，转为 MP3 ${kbps}kbps');
    } else if (ext == 'mp3') {
      out = p.join(dir, '${name}_dimini.mp3');
      codec = '-c:a libmp3lame -b:a ${kbps}k';
    } else if (ext == 'opus') {
      out = p.join(dir, '${name}_dimini.opus');
      codec = '-c:a libopus -b:a ${kbps}k';
    } else if (ext == 'aac' || ext == 'm4a') {
      out = p.join(dir, '${name}_dimini.m4a');
      codec = '-c:a aac -b:a ${kbps}k';
    } else {
      out = p.join(dir, '${name}_dimini.ogg');
      codec = '-c:a libvorbis -b:a ${kbps}k';
    }
    await _runFfmpeg('-y -i ${_q(input)} $codec ${_q(out)}', duration, onProgress, onLog);
    return out;
  }

  Future<void> _runFfmpeg(String cmd, int durationMs, void Function(double) onProgress,
      void Function(String) onLog) async {
    final done = Completer<FFmpegSession>();
    FFmpegKit.executeAsync(cmd, (session) => done.complete(session), null, (Statistics stat) {
      if (durationMs > 0) {
        onProgress((stat.getTime() / durationMs).clamp(0.0, 1.0));
      }
    });
    final session = await done.future;
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      final logs = (await session.getAllLogsAsString()) ?? '';
      final lines = logs.split('\n').where((l) => l.trim().isNotEmpty);
      String hint = '';
      if (logs.contains('Unrecognized option') || logs.contains('Error initializing filter')) {
        hint = '滤镜参数错误';
      } else if (logs.contains('No such file')) {
        hint = '找不到文件';
      } else if (logs.contains('Permission denied')) {
        hint = '没有读取权限';
      } else if (logs.contains('Unknown encoder')) {
        hint = '编码器不可用';
      } else if (logs.contains('Invalid data') || logs.contains('moov atom not found')) {
        hint = '文件已损坏或不是有效的媒体文件';
      }
      if (lines.isNotEmpty) onLog('FFmpeg 失败${hint.isEmpty ? '' : '（$hint）'}: ${lines.last}');
      throw Exception(hint.isEmpty ? 'FFmpeg 处理失败' : 'FFmpeg 处理失败：$hint');
    }
  }

  Future<int> _durationMs(String path) async {
    try {
      final info = await FFprobeKit.getMediaInformation(path);
      final ms = info.getMediaInformation()?.getDuration();
      if (ms != null) return double.tryParse(ms)?.toInt() ?? 0;
    } catch (_) {}
    return 0;
  }

  // ---------------- 打包（zip / 7z） ----------------

  Future<String> _packArchive(List<String> inputs, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog, String archiveFormat) async {
    final out = p.join(dir, '${name}_dimini${archiveExt(archiveFormat)}');
    final total = inputs.fold(0, (s, i) => s + File(i).lengthSync());
    var done = 0;
    onProgress(0.05);
    await Isolate.run(() => _writeArchive(inputs, out, archiveFormat, total, (b) {
      done += b;
      onProgress((0.05 + 0.9 * done / (total == 0 ? 1 : total)).clamp(0, 0.95));
    }));
    onProgress(1);
    return out;
  }

  static Future<void> _writeArchive(
      List<String> inputs, String out, String archiveFormat, int total, void Function(int) onBytes) async {
    final writer = await pz.ArchiveWriter.create(
      out,
      archiveFormat == '7z' ? pz.ArchiveFormat.sevenZip : pz.ArchiveFormat.zip,
      options: pz.WriteOptions(level: 9, solid: archiveFormat == '7z'),
      onProgress: onBytes,
    );
    try {
      final used = <String>{};
      for (final i in inputs) {
        var entry = p.basename(i);
        var n = 1;
        final base = p.basenameWithoutExtension(i);
        final ext = p.extension(i);
        while (!used.add(entry)) {
          entry = '${base}(${n++})$ext';
        }
        await writer.addFile(i, entry);
      }
      await writer.close();
    } catch (_) {
      await writer.abort();
      rethrow;
    }
  }

  // ---------------- 文档 ----------------

  Future<String> _documentContent(String input, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog, String archiveFormat) async {
    final ext = '.${extOf(input)}';
    final bytes = await File(input).readAsBytes();
    final originalSize = bytes.length;
    onProgress(0.4);

    if (ext == '.pdf') {
      final policy = ratio <= 0.4
          ? PdfImagePolicy.screen
          : ratio <= 0.7
              ? PdfImagePolicy.ebook
              : PdfImagePolicy.print;
      final pdf = Pdf();
      final sink = MemorySink();
      try {
        await pdf.compress(PdfInput(MemorySource(Uint8List.fromList(bytes))), sink, images: policy);
      } finally {
        pdf.dispose();
      }
      final result = sink.takeBytes();
      final out = p.join(dir, '${name}_dimini.pdf');
      await File(out).writeAsBytes(result);
      if (result.length >= originalSize * 0.97) {
        onLog('$name: PDF 里没有可压缩的图片（可能是纯文字 PDF），体积基本不变');
      } else {
        onLog('$name: PDF 内图片已压到 ${policy == PdfImagePolicy.screen ? 100 : policy == PdfImagePolicy.ebook ? 150 : 200} dpi');
      }
      onProgress(1);
      return out;
    }

    if (const ['.docx', '.xlsx', '.pptx', '.epub'].contains(ext)) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes);
        final rebuilt = Archive();
        var shrunkImages = 0;
        final entries = List<ArchiveFile>.from(archive.files);
        for (var i = 0; i < entries.length; i++) {
          final f = entries[i];
          final fname = f.name;
          final data = f.content as List<int>;
          final lower = fname.toLowerCase();
          final isImage = lower.endsWith('.jpeg') ||
              lower.endsWith('.jpg') ||
              lower.endsWith('.png') ||
              (ext == '.epub' && lower.endsWith('.webp'));
          var replaced = false;
          if (isImage && data.length > 40 * 1024) {
            final compressed = await FlutterImageCompress.compressWithList(
              Uint8List.fromList(data),
              quality: (ratio * 100).round().clamp(20, 100),
              minWidth: 1600,
              minHeight: 1600,
              format: lower.endsWith('.png') ? CompressFormat.png : CompressFormat.jpeg,
              keepExif: false,
            );
            if (compressed.length < data.length) {
              rebuilt.addFile(ArchiveFile(fname, compressed.length, compressed));
              shrunkImages++;
              replaced = true;
            }
          }
          if (!replaced) rebuilt.addFile(ArchiveFile(fname, data.length, data));
          onProgress(0.4 + 0.4 * (i + 1) / entries.length);
        }
        final encoded = ZipEncoder().encode(rebuilt, level: 9);
        final out = p.join(dir, '${name}_dimini$ext');
        await File(out).writeAsBytes(encoded);
        final size = await File(out).length();
        if (size < originalSize * 0.97) {
          onLog('$name: 压缩了文档内的 $shrunkImages 张图片');
          onProgress(1);
          return out;
        }
        await File(out).delete();
        onLog('$name: 文档内没有可压缩的大图，改为 ${archiveFormat.toUpperCase()} 打包');
      } catch (e) {
        onLog('$name: 文档无法重新打包，改为 ${archiveFormat.toUpperCase()} 打包');
      }
      return _packArchive([input], dir, name, ratio, onProgress, onLog, archiveFormat);
    }

    onLog('$name: .$ext 是文本/旧格式，改为 ${archiveFormat.toUpperCase()} 打包');
    return _packArchive([input], dir, name, ratio, onProgress, onLog, archiveFormat);
  }
}
