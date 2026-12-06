// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/statistics.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/io/file_sink.dart';
import 'package:pdf_manipulator/src/io/file_source.dart';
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

  /// [PdfImagePolicy] 的预设名，用于跨 isolate 传递（对象本身不一定可发送）。
  static String _policyName(PdfImagePolicy p) {
    if (p == PdfImagePolicy.lossless) return 'lossless';
    if (p == PdfImagePolicy.screen) return 'screen';
    if (p == PdfImagePolicy.ebook) return 'ebook';
    return 'print';
  }

  static PdfImagePolicy _policyOf(String name) => switch (name) {
        'lossless' => PdfImagePolicy.lossless,
        'screen' => PdfImagePolicy.screen,
        'ebook' => PdfImagePolicy.ebook,
        _ => PdfImagePolicy.print,
      };

  /// 在（后台）isolate 里完成一次 PDF 重压缩：文件流式读写，不把整份文件读进内存。
  static Future<void> _compressPdfFile(String input, String out, String policyName) async {
    final pdf = Pdf();
    try {
      final source = await FileSource.open(File(input));
      try {
        final sink = await FileSink.open(File(out));
        try {
          await pdf.compress(PdfInput(source), sink, images: _policyOf(policyName));
        } finally {
          await sink.close();
        }
      } finally {
        await source.close();
      }
    } finally {
      pdf.dispose();
    }
  }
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
      onLog('$name: GIF 动图按比例缩小画面并重建调色板');
      // 单次 palettegen/paletteuse：ffmpeg 默认的 GIF 编码器会逐帧 256 色调色板
      // 且不做帧差，实测常把小 GIF 压大；先统计全局调色板再量化明显更省。
      final ok = await _runFfmpeg(
        '-y -i ${_q(input)} -vf '
        '"fps=12,scale=trunc(iw*$s/2)*2:-2:flags=lanczos,split[a][b];'
        '[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5" '
        '-loop 0 ${_q(out)}',
        duration,
        onProgress,
        onLog,
      ).then((_) => true).catchError((Object e) {
        onLog('$name: GIF 调色板重建失败（$e），改用普通缩放');
        return false;
      });
      if (!ok) {
        await _runFfmpeg('-y -i ${_q(input)} -vf "scale=trunc(iw*$s/2)*2:-2" -loop 0 ${_q(out)}',
            duration, onProgress, onLog);
      }
      onProgress(1);
      return _noLarger(input, out);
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
    onProgress(0.25);
    // 只给一次固定质量，对"已经很省"的源图经常压不动（甚至变大）。
    // 这里按 质量→体积 试探 2~3 档，取明显更小的那个；PNG 走无损、不重复试。
    final format = outExt == 'png'
        ? CompressFormat.png
        : outExt == 'webp'
            ? CompressFormat.webp
            : CompressFormat.jpeg;
    var quality = (ratio * 100).round().clamp(10, 100);
    var best = await FlutterImageCompress.compressAndGetFile(
      input,
      out,
      quality: quality,
      format: format,
      minWidth: 1280,
      minHeight: 1280,
    );
    if (best == null) throw Exception('图片压缩失败');
    if (format != CompressFormat.png) {
      final originalLen = await File(input).length();
      var bestLen = await File(out).length();
      var tries = 0;
      while (tries < 2 && quality > 25 && bestLen > originalLen * 0.85) {
        quality = (quality * 0.65).round().clamp(10, 100);
        final tmp = p.join(dir, '${name}_dimini_try$tries.$outExt');
        final next = await FlutterImageCompress.compressAndGetFile(
          input,
          tmp,
          quality: quality,
          format: format,
          minWidth: 1280,
          minHeight: 1280,
        );
        if (next == null) break;
        final nextLen = await File(tmp).length();
        if (nextLen < bestLen) {
          bestLen = nextLen;
          await File(tmp).rename(out);
        } else {
          try {
            await File(tmp).delete();
          } catch (_) {}
        }
        tries++;
      }
    }
    onProgress(1);
    // 西文：JPEG 之外再试一次 WebP（libwebp 编码，同质量通常小 15%~30%）。
    // 只有明显更小才换，避免"静默改变用户文件格式"带来困扰。
    if (outExt == 'jpg') {
      final webpOut = p.join(dir, '${name}_dimini.webp');
      try {
        final webp = await FlutterImageCompress.compressAndGetFile(
          input,
          webpOut,
          quality: quality,
          format: CompressFormat.webp,
          minWidth: 1280,
          minHeight: 1280,
        );
        if (webp != null) {
          final jpgLen = await File(out).length();
          final webpLen = await File(webpOut).length();
          if (webpLen < jpgLen * 0.92) {
            try {
              await File(out).delete();
            } catch (_) {}
            onLog('$name: 改用 WebP 编码（比 JPEG 小 ${(((jpgLen - webpLen) / jpgLen) * 100).round()}%）');
            return await _noLarger(input, webpOut);
          }
          try {
            await File(webpOut).delete();
          } catch (_) {}
        }
      } catch (_) {
        // 设备不支持 WebP 编码时忽略，继续用 JPEG 结果
      }
    }
    return _noLarger(input, out);
  }

  /// 压缩结果反而变大时用原文件顶替：小图/已高压缩的 PNG、WebP 重编码后
  /// 体积涨是常态，"压缩"反而变大对用户是明确的负面体验。
  Future<String> _noLarger(String input, String out) async {
    try {
      final inLen = await File(input).length();
      final outLen = await File(out).length();
      if (outLen >= inLen && out != input) {
        try {
          await File(out).delete();
        } catch (_) {}
        return input;
      }
    } catch (_) {}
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
    // 按源文件码率 × 压缩比给出目标码率：CRF 只保证"画质档位"，
    // 源本身低码率（如 1080p 2.6Mbps）用 ultrafast 重编码反而会变大。
    final inBytes = await File(input).length();
    final srcKbps = duration > 0 ? inBytes * 8 / duration : 0.0;
    final targetKbps = srcKbps > 0 ? (srcKbps * scale).round().clamp(150, 12000) : 0;
    final rateArgs = targetKbps > 0
        ? '-b:v ${targetKbps}k -maxrate ${(targetKbps * 1.3).round()}k '
            '-bufsize ${(targetKbps * 2).round()}k'
        : '-crf $crf';
    // 短视频用更慢的 preset（同码率下画质更好、体积更小），长视频优先速度。
    final preset = duration > 0 && duration <= 60000 ? 'medium' : 'veryfast';
    final cmd =
        "-y -i ${_q(input)} -vf \"scale=-2:'min(trunc(ih*$s/2)*2,$maxHeight)'\" -c:v libx264 $rateArgs -preset $preset -c:a aac -b:a 128k -sn -dn -movflags +faststart ${_q(out)}";
    await _runFfmpeg(cmd, duration, onProgress, onLog);
    return _noLarger(input, out);
  }

  // ---------------- 音频 ----------------

  Future<String> _audio(String input, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog) async {
    final ext = extOf(input);
    final duration = await _durationMs(input);
    // 目标码率同时受"档位"和"源码率"约束：源本身只有 100kbps 时按 192k 重编码
    // 反而变大（无损格式如短 flac 尤其明显），所以取两者的较小值。
    final srcKbps = duration > 0 ? File(input).lengthSync() * 8 / duration : 0.0;
    final wanted = (320 * ratio).round();
    final kbps = (srcKbps > 0 ? math.min(wanted, (srcKbps * ratio).round()) : wanted).clamp(48, 320);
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
    return _noLarger(input, out);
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
      final dur = info.getMediaInformation()?.getDuration();
      // ffprobe 的 duration 是"秒"的字符串（如 "17.03"），不是毫秒。早期版本
      // 直接 toInt() 当毫秒用，导致按码率估目标值时算出上百万 kbps，
      // 1080p 视频反而被重编码放大。
      final secs = dur == null ? null : double.tryParse(dur);
      if (secs != null && secs > 0) return (secs * 1000).round();
    } catch (_) {}
    return 0;
  }

  // ---------------- 打包（zip / 7z） ----------------

  /// 打包在独立 isolate 里做（压缩纯 Dart，几万个小文件会占满主线程），
  /// 进度用 [SendPort] 传字节数回主 isolate —— 绝不能把回调闭包塞进
  /// `Isolate.run`，闭包捕获了 State/ChangeNotifier，会抛
  /// "Illegal argument in isolate message" 并甩出一大段看不懂的栈。
  Future<String> _packArchive(List<String> inputs, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog, String archiveFormat) async {
    final out = p.join(dir, '${name}_dimini${archiveExt(archiveFormat)}');
    var total = 0;
    for (final i in inputs) {
      try {
        total += File(i).lengthSync();
      } catch (_) {
        // 读不到的单个文件不影响整体，真正写条目时会抛出更具体的错误
      }
    }
    onProgress(0.05);

    final progress = ReceivePort();
    final errors = ReceivePort();
    final exits = ReceivePort();
    final done = Completer<void>();
    var written = 0;

    progress.listen((msg) {
      if (msg is! int) return;
      written += msg;
      final pct = 0.05 + 0.9 * written / (total == 0 ? 1 : total);
      onProgress(pct.clamp(0, 0.95));
    });
    errors.listen((msg) {
      if (done.isCompleted) return;
      final error = msg is List && msg.isNotEmpty ? msg.first : msg;
      done.completeError(error is String ? Exception(error) : error);
    });
    exits.listen((_) {
      if (!done.isCompleted) done.complete();
    });

    try {
      await Isolate.spawn<_ArchiveJob>(
        _writeArchiveWorker,
        _ArchiveJob(progress.sendPort, inputs, out, archiveFormat),
        onError: errors.sendPort,
        onExit: exits.sendPort,
        errorsAreFatal: true,
      );
      await done.future;
    } catch (e) {
      // 半成品不留在用户目录里，错误文案保持一句人话（详细原因写进日志）
      try {
        final f = File(out);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
      onLog('打包失败：${_shortError(e)}');
      rethrow;
    } finally {
      progress.close();
      errors.close();
      exits.close();
    }

    onProgress(1);
    // 单文件打包时常出现"包比原文件还大"（如 73B 的 csv 压成 210B 的 zip），
    // 多文件打包是为了合并成一个文件，体积变大仍保留。
    if (inputs.length == 1) return _noLarger(inputs.first, out);
    return out;
  }

  static String _shortError(Object e) {
    final raw = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return raw.length <= 160 ? raw : '${raw.substring(0, 160)}…';
  }

  // ---------------- 文档 ----------------

  Future<String> _documentContent(String input, String dir, String name, double ratio,
      void Function(double) onProgress, void Function(String) onLog, String archiveFormat) async {
    final ext = '.${extOf(input)}';
    final originalSize = await File(input).length();
    onProgress(0.15);

    if (ext == '.pdf') {
      // 图片重编码（降到 100–200dpi）在 300 页级的大 PDF 上会占用海量内存并长时间
      // 卡住界面，大文件改用无损策略（只重压流、去重图片，体积仍会变小）。
      final heavy = originalSize <= 8 * 1024 * 1024;
      final policy = !heavy
          ? PdfImagePolicy.lossless
          : ratio <= 0.4
              ? PdfImagePolicy.screen
              : ratio <= 0.7
                  ? PdfImagePolicy.ebook
                  : PdfImagePolicy.print;
      final out = p.join(dir, '${name}_dimini.pdf');
      var compressedSize = 0;
      // 放到后台 isolate 跑：pdf_oxide 的压缩是同步 FFI 调用，留在主 isolate 会把
      // 界面连同动画一起冻住（用户反馈的"黑屏卡死"）。失败再回主 isolate 兜底。
      try {
        await Isolate.run(() => _compressPdfFile(input, out, _policyName(policy)));
      } catch (e) {
        await _compressPdfFile(input, out, _policyName(policy));
      }
      compressedSize = await File(out).length();
      if (compressedSize >= originalSize * 0.97) {
        onLog('$name: PDF 里没有可压缩的图片（可能是纯文字 PDF），体积基本不变');
      } else {
        onLog('$name: PDF 已重压缩（${heavy ? '图片降采样' : '大文件无损重压'}）');
      }
      onProgress(1);
      return out;
    }

    if (const ['.docx', '.xlsx', '.pptx', '.epub'].contains(ext)) {
      final bytes = await File(input).readAsBytes();
      onProgress(0.35);
      // 纯 Dart 的解包/重打包会把整份文档展开在内存里，超大文件直接降级为打包，
      // 避免低内存机型直接 OOM 或长时间卡住界面
      if (bytes.length > 96 * 1024 * 1024) {
        onLog('$name: 文件过大（${(bytes.length / 1048576).toStringAsFixed(0)} MB），改为 ${archiveFormat.toUpperCase()} 打包');
        return _packArchive([input], dir, name, ratio, onProgress, onLog, archiveFormat);
      }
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

// ---------------------------------------------------------------------------
// 打包 isolate 的入口（顶层函数 + 只含可发送字段的数据包）
// ---------------------------------------------------------------------------

class _ArchiveJob {
  _ArchiveJob(this.progress, this.inputs, this.out, this.archiveFormat);

  final SendPort progress;
  final List<String> inputs;
  final String out;
  final String archiveFormat;
}

Future<void> _writeArchiveWorker(_ArchiveJob job) async {
  final writer = await pz.ArchiveWriter.create(
    job.out,
    job.archiveFormat == '7z' ? pz.ArchiveFormat.sevenZip : pz.ArchiveFormat.zip,
    options: pz.WriteOptions(level: 9, solid: job.archiveFormat == '7z'),
    onProgress: job.progress.send,
  );
  try {
    final used = <String>{};
    for (final input in job.inputs) {
      var entry = p.basename(input);
      var n = 1;
      final base = p.basenameWithoutExtension(input);
      final ext = p.extension(input);
      while (!used.add(entry)) {
        entry = '$base(${n++})$ext';
      }
      await writer.addFile(input, entry);
    }
    await writer.close();
  } catch (_) {
    try {
      await writer.abort();
    } catch (_) {}
    rethrow;
  }
}