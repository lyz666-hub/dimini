import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// 压缩包里的一个条目（文件或目录）。
class ArchiveEntry {
  /// 相对解压目录的路径，统一使用 '/' 分隔。
  final String name;

  /// 文件大小（字节），目录为 0。
  final int size;

  /// 是否目录。
  final bool isDir;

  const ArchiveEntry({required this.name, required this.size, this.isDir = false});

  @override
  String toString() => 'ArchiveEntry($name, $size, isDir: $isDir)';
}

/// 解压结果。
class UnzipResult {
  /// 解压目录（绝对路径）。
  final String dir;

  /// 解压出来的条目列表。
  final List<ArchiveEntry> entries;

  /// 解压出来的总字节数。
  final int totalBytes;

  const UnzipResult({required this.dir, required this.entries, required this.totalBytes});
}

/// 解压服务。
///
/// zip / tar / gz / bz2 / xz / zst 系列由纯 Dart 解码（[archive] 包），
/// 7z / rar 交给 Android 原生（Kotlin + commons-compress / junrar）。
///
/// 所有方法失败时抛出的异常都只带中文提示，页面直接交给 [UnzipService.humanError]
/// 转成用户能看懂的话即可，不会把英文堆栈暴露给用户。
class UnzipService {
  UnzipService._();

  /// 7z / rar 原生解压通道。
  static const MethodChannel _channel = MethodChannel('dimini/archive');

  /// 单个文件解压后的上限（4 GB），防止压缩炸弹。
  static const int maxEntryBytes = 4 * 1024 * 1024 * 1024;

  /// 一次解压的总大小上限（4 GB），防止压缩炸弹。
  static const int maxTotalBytes = 4 * 1024 * 1024 * 1024;

  /// 支持的压缩包扩展名（小写、不带点）。
  static const List<String> supportedExts = <String>[
    'zip',
    '7z',
    'rar',
    'tar',
    'gz',
    'tgz',
    'bz2',
    'xz',
    'zst',
    'jar',
    'apk',
    'bz',
    'tbz',
    'tbz2',
    'txz',
    'tzst',
  ];

  /// 取小写扩展名（不带点），没有扩展名时返回空串。
  static String extOf(String path) {
    final name = p.basename(path.replaceAll('\\', '/'));
    final index = name.lastIndexOf('.');
    if (index <= 0 || index == name.length - 1) return '';
    return name.substring(index + 1).toLowerCase();
  }

  /// 判断这个路径是不是支持解压的压缩包（只看扩展名）。
  static bool supports(String path) => _kindOf(path) != null;

  /// 打开并检查压缩包，失败时抛出中文异常。
  ///
  /// 只做轻量校验：文件存在、扩展名支持、文件头魔数正确（7z/rar 交给原生侧打开）。
  static Future<void> validate(String path) async {
    final kind = _kindOf(path);
    if (kind == null) {
      throw UnsupportedError('暂不支持 ${_extLabel(path)} 格式，可以先用压缩软件转成 zip 再试');
    }
    final file = File(path);
    if (!await file.exists()) {
      throw _UnzipFailure('找不到这个文件，可能已经被移动或者删除了');
    }
    final size = await file.length();
    if (size == 0) {
      throw _UnzipFailure('这个压缩包是空的，没法解压');
    }
    if (kind == _Kind.sevenZip || kind == _Kind.rar) {
      try {
        await _channel.invokeMethod<Object?>('list', <String, Object?>{'path': path});
        return;
      } on MissingPluginException {
        throw _UnzipFailure('当前版本还不支持 ${_kindLabel(kind)} 解压，请更新 App 后再试。可以先用压缩软件转成 zip');
      } on PlatformException catch (e) {
        throw _UnzipFailure(_nativeMessage(e));
      }
    }
    final raf = await file.open();
    var head = Uint8List(0);
    try {
      head = await raf.read(4096);
    } finally {
      await raf.close();
    }
    final ext = extOf(path);
    if (kind == _Kind.zip) {
      if (!_looksLikeZip(head)) {
        throw _UnzipFailure('这个文件不是有效的 ${_extLabel(path)} 压缩包，可能已经损坏了');
      }
      return;
    }
    if (kind == _Kind.tar) {
      if (!_tarHeaderChecksumMatches(head)) {
        throw _UnzipFailure('这个文件不是有效的 tar 压缩包，可能已经损坏了');
      }
      return;
    }
    // 单流压缩格式（gz / bz2 / xz / zst 及对应的 tar 变体）。
    if (!_looksLikeCompressed(head, ext)) {
      throw _UnzipFailure('这个文件不是有效的 ${_extLabel(path)} 压缩包，可能已经损坏了');
    }
  }

  /// 把异常翻译成中文提示，绝不把英文堆栈丢给用户。
  static String humanError(Object e) => _describeError(e);

  /// 解压 [archivePath] 到 [outDir] 目录（目录不存在会自动创建）。
  ///
  /// [onProgress] 进度 0~1；[onLog] 用于展示“正在解压 xxx”这类日志。
  static Future<UnzipResult> extractAll(
    String archivePath,
    String outDir, {
    void Function(double p)? onProgress,
    void Function(String log)? onLog,
  }) async {
    final kind = _kindOf(archivePath);
    if (kind == null) {
      throw UnsupportedError('暂不支持 ${_extLabel(archivePath)} 格式，可以先用压缩软件转成 zip 再试');
    }
    final file = File(archivePath);
    if (!await file.exists()) {
      throw _UnzipFailure('找不到这个文件，可能已经被移动或者删除了');
    }
    final outAbs = p.normalize(p.absolute(outDir));
    await Directory(outAbs).create(recursive: true);

    if (kind == _Kind.sevenZip || kind == _Kind.rar) {
      onLog?.call('正在用系统解压引擎处理 ${p.basename(archivePath)}');
      return _extractNative(archivePath, outAbs, kind, onProgress, onLog);
    }

    // 纯 Dart 解码放到独立 isolate，避免大压缩包卡住界面。
    final receive = ReceivePort();
    StreamSubscription<dynamic>? subscription;
    try {
      // 用 Isolate.spawn + 静态入口函数，而不是 Isolate.run(闭包)：
      // 发送闭包会把外层捕获的 Flutter 状态（Binding/AnimationController）
      // 一起带上，运行时抛 "object is unsendable"。
      final sendPort = receive.sendPort;
      final done = Completer<Map<String, Object?>>();
      subscription = receive.listen((dynamic message) {
        if (message is Map) {
          if (!done.isCompleted) done.complete(Map<String, Object?>.from(message));
          return;
        }
        if (message is! List || message.length < 2) return;
        final tag = message[0];
        if (tag == 'p') {
          final value = message[1];
          if (value is num) onProgress?.call(value.toDouble().clamp(0.0, 1.0));
        } else if (tag == 'l') {
          final text = message[1];
          if (text is String && text.isNotEmpty) onLog?.call(text);
        }
      });
      await Isolate.spawn(
        _unzipWorkerEntry,
        <Object?>[sendPort, archivePath, outAbs, kind.index],
        debugName: 'dimini-unzip',
      );
      final data = await done.future;
      if (data['ok'] != true) {
        throw _UnzipFailure(data['message'] as String? ?? '解压失败，请稍后重试');
      }
      final entries = <ArchiveEntry>[];
      final rawEntries = data['entries'];
      if (rawEntries is List) {
        for (final item in rawEntries) {
          if (item is! Map) continue;
          final name = item['name'];
          final size = item['size'];
          if (name is! String) continue;
          entries.add(ArchiveEntry(
            name: name,
            size: size is num ? size.toInt() : 0,
            isDir: item['isDir'] == true,
          ));
        }
      }
      final totalBytes = data['totalBytes'];
      return UnzipResult(
        dir: outAbs,
        entries: entries,
        totalBytes: totalBytes is num ? totalBytes.toInt() : 0,
      );
    } on RemoteError {
      throw _UnzipFailure('解压失败，请稍后重试；如果一直失败，可以先用压缩软件把文件转成 zip 再试');
    } finally {
      await subscription?.cancel();
      receive.close();
    }
  }

  // ---------------------------------------------------------------------------
  // 原生解压（7z / rar）
  // ---------------------------------------------------------------------------

  static Future<UnzipResult> _extractNative(
    String archivePath,
    String outDir,
    _Kind kind,
    void Function(double p)? onProgress,
    void Function(String log)? onLog,
  ) async {
    final hasCallback = onProgress != null || onLog != null;
    if (hasCallback) {
      _channel.setMethodCallHandler((MethodCall call) async {
        if (call.method != 'progress') return null;
        final args = call.arguments;
        if (args is! Map) return null;
        final value = args['progress'];
        if (value is num) onProgress?.call(value.toDouble().clamp(0.0, 1.0));
        final log = args['log'];
        if (log is String && log.isNotEmpty) onLog?.call(log);
        return null;
      });
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('extractAll', <String, Object?>{
        'path': archivePath,
        'outDir': outDir,
        'type': kind == _Kind.sevenZip ? '7z' : 'rar',
      });
      final map = raw is Map ? raw : const <Object?, Object?>{};
      final entries = <ArchiveEntry>[];
      final rawEntries = map['entries'];
      if (rawEntries is List) {
        for (final item in rawEntries) {
          if (item is! Map) continue;
          final name = item['name'];
          final size = item['size'];
          if (name is! String) continue;
          entries.add(ArchiveEntry(
            name: name,
            size: size is num ? size.toInt() : 0,
            isDir: item['isDir'] == true,
          ));
        }
      }
      final totalBytes = map['totalBytes'];
      return UnzipResult(
        dir: outDir,
        entries: entries,
        totalBytes: totalBytes is num ? totalBytes.toInt() : 0,
      );
    } on MissingPluginException {
      throw _UnzipFailure('当前版本还不支持 ${_kindLabel(kind)} 解压，请更新 App 后再试。可以先用压缩软件转成 zip');
    } on PlatformException catch (e) {
      throw _UnzipFailure(_nativeMessage(e));
    } finally {
      if (hasCallback) _channel.setMethodCallHandler(null);
    }
  }

  // ---------------------------------------------------------------------------
  // isolate 里的纯 Dart 解压
  // ---------------------------------------------------------------------------

  /// 在独立 isolate 里执行解压，进度/日志通过 [SendPort] 回传。
  /// 独立 isolate 入口：只接收可发送的参数（SendPort / String / int）。
  static void _unzipWorkerEntry(List<Object?> args) {
    final sender = args[0] as SendPort;
    final path = args[1] as String;
    final outDir = args[2] as String;
    final kindIndex = args[3] as int;
    _isolateWorker(sender, path, outDir, kindIndex).then((result) {
      sender.send(result);
    });
  }
  static Future<Map<String, Object?>> _isolateWorker(
    SendPort sender,
    String archivePath,
    String outDir,
    int kindIndex,
  ) async {
    var lastProgress = -1.0;
    var lastLogMs = 0;

    void reportProgress(double value) {
      final fraction = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
      if (fraction <= lastProgress) return;
      if (fraction < 1.0 && fraction - lastProgress < 0.005) return;
      lastProgress = fraction;
      sender.send(<Object?>['p', fraction]);
    }

    void reportLog(String text) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - lastLogMs < 160) return;
      lastLogMs = now;
      sender.send(<Object?>['l', text]);
    }

    try {
      final kind = _Kind.values[kindIndex];
      final result = await _extractWithDart(archivePath, outDir, kind, reportProgress, reportLog);
      return <String, Object?>{
        'ok': true,
        'entries': result.$1,
        'totalBytes': result.$2,
      };
    } catch (e) {
      return <String, Object?>{'ok': false, 'message': _describeError(e)};
    }
  }

  static Future<(List<Map<String, Object?>>, int)> _extractWithDart(
    String archivePath,
    String outDir,
    _Kind kind,
    void Function(double) progress,
    void Function(String) log,
  ) async {
    switch (kind) {
      case _Kind.zip:
        return _extractZip(archivePath, outDir, progress, log);
      case _Kind.tar:
        return _extractTarFile(archivePath, outDir, progress, log);
      case _Kind.compressed:
        return _extractCompressed(archivePath, outDir, progress, log);
      case _Kind.sevenZip:
      case _Kind.rar:
        throw _UnzipFailure('当前版本还不支持这个格式，请更新 App 后再试');
    }
  }

  /// zip / jar / apk
  static Future<(List<Map<String, Object?>>, int)> _extractZip(
    String archivePath,
    String outDir,
    void Function(double) progress,
    void Function(String) log,
  ) async {
    final input = InputFileStream(archivePath);
    try {
      final archive = ZipDecoder().decodeStream(input, verify: true);
      final files = archive.files;
      var expected = 0;
      for (final file in files) {
        if (file.isFile && !file.isSymbolicLink) expected += file.size;
      }
      if (expected > maxTotalBytes) {
        throw _UnzipFailure('解压后总大小约 ${_fmtSize(expected)}，超过 ${_fmtSize(maxTotalBytes)} 限制，已停止解压');
      }
      var written = 0;
      final entries = <Map<String, Object?>>[];
      for (final file in files) {
        final rel = _safeRelPath(file.name);
        if (rel == null) {
          log('已跳过不安全的路径：${file.name}');
          continue;
        }
        final target = p.join(outDir, rel);
        if (file.isDirectory || file.name.endsWith('/')) {
          Directory(target).createSync(recursive: true);
          entries.add(<String, Object?>{'name': rel, 'size': 0, 'isDir': true});
          continue;
        }
        if (file.isSymbolicLink) {
          // 不落软链接，避免被指向压缩包外面的位置。
          log('已跳过软链接：$rel');
          continue;
        }
        if (file.size > maxEntryBytes) {
          throw _UnzipFailure('压缩包里有超大文件（$rel），超过 ${_fmtSize(maxEntryBytes)} 限制，已停止解压');
        }
        Directory(p.dirname(target)).createSync(recursive: true);
        final out = OutputFileStream(target);
        try {
          file.writeContent(out);
        } finally {
          out.closeSync();
        }
        final size = out.length;
        written += size;
        if (written > maxTotalBytes) {
          throw _UnzipFailure('解压后总大小超过 ${_fmtSize(maxTotalBytes)} 限制，已停止解压');
        }
        entries.add(<String, Object?>{'name': rel, 'size': size, 'isDir': false});
        log('正在解压 $rel');
        if (expected > 0) progress(written / expected);
      }
      progress(1.0);
      return (entries, written);
    } on ArchivePasswordException {
      throw _UnzipFailure('这个压缩包有密码，暂时无法解压');
    } finally {
      input.closeSync();
    }
  }

  /// tar
  static Future<(List<Map<String, Object?>>, int)> _extractTarFile(
    String archivePath,
    String outDir,
    void Function(double) progress,
    void Function(String) log,
  ) async {
    final total = await File(archivePath).length();
    final input = InputFileStream(archivePath);
    try {
      return await _readTar(
        input,
        outDir,
        progress,
        log,
        () => total <= 0 ? 0.0 : input.position / total,
      );
    } finally {
      input.closeSync();
    }
  }

  /// gz / tgz / bz2 / xz / zst 系列
  static Future<(List<Map<String, Object?>>, int)> _extractCompressed(
    String archivePath,
    String outDir,
    void Function(double) progress,
    void Function(String) log,
  ) async {
    final ext = extOf(archivePath);
    final total = await File(archivePath).length();
    final requireTar = const <String>{'tgz', 'tbz', 'tbz2', 'txz', 'tzst'}.contains(ext);

    // 先探测解压后的内容是不是 tar（只读 512 字节头，不会整包解两遍）。
    var isTar = false;
    final probeInput = InputFileStream(archivePath);
    try {
      final probe = _decodeLazy(ext, probeInput);
      try {
        isTar = _probeTar(probe);
      } finally {
        try {
          probe.closeSync();
        } catch (_) {
          // 探测用的流没读到结尾，关闭时报错可以忽略。
        }
      }
    } finally {
      probeInput.closeSync();
    }

    if (!isTar) {
      if (requireTar) {
        throw _UnzipFailure('这个 ${_extLabel(archivePath)} 压缩包里不是 tar 内容，可能已经损坏');
      }
      return _extractSingleFile(archivePath, outDir, ext, progress, log);
    }

    final input = InputFileStream(archivePath);
    try {
      final stream = _decodeLazy(ext, input);
      final result = await _readTar(
        stream,
        outDir,
        progress,
        log,
        () => total <= 0 ? 0.0 : input.position / total,
      );
      // 读掉尾部数据，触发 gzip / xz 等格式的校验。
      final tail = Uint8List(32 * 1024);
      while (true) {
        final read = stream.readInto(tail, 0, tail.length);
        if (read <= 0) break;
      }
      return result;
    } finally {
      input.closeSync();
    }
  }

  /// 单文件压缩（比如 a.txt.gz），解出一个去掉压缩扩展名的文件。
  static Future<(List<Map<String, Object?>>, int)> _extractSingleFile(
    String archivePath,
    String outDir,
    String ext,
    void Function(double) progress,
    void Function(String) log,
  ) async {
    final total = await File(archivePath).length();
    var base = _safeFileName(p.basenameWithoutExtension(p.basename(archivePath)));
    if (base.trim().isEmpty) base = '解压文件';
    var target = p.join(outDir, base);
    var index = 1;
    while (File(target).existsSync() || Directory(target).existsSync()) {
      target = p.join(outDir, '$base($index)');
      index++;
    }
    final input = InputFileStream(archivePath);
    final out = OutputFileStream(target);
    var closed = false;
    try {
      final stream = _decodeLazy(ext, input);
      final buffer = Uint8List(64 * 1024);
      var written = 0;
      while (true) {
        final read = stream.readInto(buffer, 0, buffer.length);
        if (read <= 0) break;
        out.writeBytes(buffer, length: read);
        written += read;
        if (written > maxEntryBytes) {
          throw _UnzipFailure('解压出来的文件超过 ${_fmtSize(maxEntryBytes)} 限制，已停止解压');
        }
        if (total > 0) progress(input.position / total);
      }
      out.closeSync();
      closed = true;
      log('正在解压 $base');
      progress(1.0);
      return (
        <Map<String, Object?>>[
          <String, Object?>{'name': base, 'size': written, 'isDir': false},
        ],
        written,
      );
    } catch (_) {
      if (!closed) {
        try {
          out.closeSync();
        } catch (_) {
          // 忽略关闭时的次生异常。
        }
      }
      try {
        File(target).deleteSync();
      } catch (_) {
        // 清理不完整文件，失败也无所谓。
      }
      rethrow;
    } finally {
      input.closeSync();
    }
  }

  /// 用 tar 解码器流式解出条目（tar 文件、或压缩包解开后是 tar）。
  static Future<(List<Map<String, Object?>>, int)> _readTar(
    InputStream stream,
    String outDir,
    void Function(double) progress,
    void Function(String) log,
    double Function() fraction,
  ) async {
    final entries = <Map<String, Object?>>[];
    var written = 0;
    TarDecoder().decodeStream(
      stream,
      verify: true,
      keepEntries: false,
      callback: (ArchiveFile file) {
        final rel = _safeRelPath(file.name);
        if (rel == null) {
          log('已跳过不安全的路径：${file.name}');
          return;
        }
        if (file.isSymbolicLink || file.isHardLink) {
          // 不落软链接/硬链接，避免指向压缩包外面的位置。
          log('已跳过链接：$rel');
          return;
        }
        final target = p.join(outDir, rel);
        if (file.isDirectory || file.name.endsWith('/')) {
          Directory(target).createSync(recursive: true);
          entries.add(<String, Object?>{'name': rel, 'size': 0, 'isDir': true});
          return;
        }
        if (file.size > maxEntryBytes) {
          throw _UnzipFailure('压缩包里有超大文件（$rel），超过 ${_fmtSize(maxEntryBytes)} 限制，已停止解压');
        }
        Directory(p.dirname(target)).createSync(recursive: true);
        final out = OutputFileStream(target);
        try {
          file.writeContent(out);
        } finally {
          out.closeSync();
        }
        final size = out.length;
        written += size;
        if (written > maxTotalBytes) {
          throw _UnzipFailure('解压后总大小超过 ${_fmtSize(maxTotalBytes)} 限制，已停止解压');
        }
        entries.add(<String, Object?>{'name': rel, 'size': size, 'isDir': false});
        log('正在解压 $rel');
        final value = fraction();
        progress(value.isFinite ? value : 0.0);
      },
    );
    progress(1.0);
    return (entries, written);
  }

  // ---------------------------------------------------------------------------
  // 工具方法
  // ---------------------------------------------------------------------------

  static _Kind? _kindOf(String path) {
    switch (extOf(path)) {
      case 'zip':
      case 'jar':
      case 'apk':
        return _Kind.zip;
      case '7z':
        return _Kind.sevenZip;
      case 'rar':
        return _Kind.rar;
      case 'tar':
        return _Kind.tar;
      case 'gz':
      case 'tgz':
      case 'bz2':
      case 'bz':
      case 'tbz':
      case 'tbz2':
      case 'xz':
      case 'txz':
      case 'zst':
      case 'tzst':
        return _Kind.compressed;
    }
    return null;
  }

  static InputStream _decodeLazy(String ext, InputStream input) {
    switch (ext) {
      case 'bz':
      case 'bz2':
      case 'tbz':
      case 'tbz2':
        return BZip2Decoder().decodeLazy(input, verify: true);
      case 'xz':
      case 'txz':
        return XZDecoder().decodeLazy(input, verify: true);
      case 'zst':
      case 'tzst':
        return ZstdDecoder().decodeLazy(input, verify: true);
      default:
        return GZipDecoder().decodeLazy(input, verify: true);
    }
  }

  static bool _probeTar(InputStream stream) {
    final header = Uint8List(512);
    var filled = 0;
    while (filled < 512) {
      final read = stream.readInto(header, filled, 512 - filled);
      if (read <= 0) break;
      filled += read;
    }
    if (filled < 512) return false;
    return _tarHeaderChecksumMatches(header);
  }

  static bool _tarHeaderChecksumMatches(List<int> header) {
    if (header.length < 512) return false;
    final stored = _parseTarOctal(header, 148, 156);
    if (stored <= 0) return false;
    var unsigned = 0;
    var signed = 0;
    for (var i = 0; i < 512; i++) {
      final byte = (i >= 148 && i < 156) ? 0x20 : (header[i] & 0xff);
      unsigned += byte;
      signed += byte >= 128 ? byte - 256 : byte;
    }
    return stored == unsigned || stored == signed;
  }

  static int _parseTarOctal(List<int> header, int start, int end) {
    var value = 0;
    var seen = false;
    for (var i = start; i < end; i++) {
      final byte = header[i] & 0xff;
      if (byte == 0) break;
      if (byte == 0x20) {
        if (seen) break;
        continue;
      }
      if (byte < 0x30 || byte > 0x37) return -1;
      value = value * 8 + (byte - 0x30);
      seen = true;
    }
    return seen ? value : -1;
  }

  static bool _looksLikeZip(Uint8List head) {
    for (var i = 0; i + 3 < head.length; i++) {
      if (head[i] == 0x50 && head[i + 1] == 0x4B) {
        final third = head[i + 2];
        final fourth = head[i + 3];
        if ((third == 0x03 && fourth == 0x04) ||
            (third == 0x05 && fourth == 0x06) ||
            (third == 0x07 && fourth == 0x08)) {
          return true;
        }
      }
    }
    return false;
  }

  static bool _looksLikeCompressed(Uint8List head, String ext) {
    if (head.length < 4) return false;
    switch (ext) {
      case 'bz':
      case 'bz2':
      case 'tbz':
      case 'tbz2':
        return head[0] == 0x42 && head[1] == 0x5A && head[2] == 0x68;
      case 'xz':
      case 'txz':
        return head[0] == 0xFD && head[1] == 0x37 && head[2] == 0x7A && head[3] == 0x58;
      case 'zst':
      case 'tzst':
        return head[0] == 0x28 && head[1] == 0xB5 && head[2] == 0x2F && head[3] == 0xFD;
      default:
        return head[0] == 0x1F && head[1] == 0x8B;
    }
  }

  /// 把压缩包里的路径归一成安全的相对路径，不安全就返回 null（zip-slip 防护）。
  static String? _safeRelPath(String raw) {
    if (raw.isEmpty) return null;
    var name = raw.replaceAll('\\', '/').replaceAll('\u0000', '');
    while (name.startsWith('/')) {
      name = name.substring(1);
    }
    if (name.isEmpty || name == '.' || name == '..') return null;
    if (RegExp(r'^[A-Za-z]:').hasMatch(name)) return null;
    final segments = name.split('/');
    final parts = <String>[];
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') return null;
      parts.add(segment);
    }
    if (parts.isEmpty) return null;
    return parts.join('/');
  }

  static String _safeFileName(String name) {
    return name
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_')
        .trim();
  }

  static String _nativeMessage(PlatformException e) {
    final message = e.message;
    if (message != null && message.trim().isNotEmpty) return message.trim();
    return '解压失败，请稍后重试';
  }

  static String _kindLabel(_Kind kind) {
    switch (kind) {
      case _Kind.sevenZip:
        return '7z';
      case _Kind.rar:
        return 'rar';
      case _Kind.zip:
        return 'zip';
      case _Kind.tar:
        return 'tar';
      case _Kind.compressed:
        return '压缩';
    }
  }

  static String _extLabel(String path) {
    final ext = extOf(path);
    if (ext.isEmpty) return '这种';
    return ext.toUpperCase();
  }

  static String _fmtSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  static bool _hasChinese(String text) => RegExp(r'[\u4e00-\u9fa5]').hasMatch(text);

  /// 把任意异常翻译成中文提示。
  static String _describeError(Object e) {
    if (e is _UnzipFailure) return e.message;
    if (e is UnsupportedError) return e.message ?? '暂不支持这个压缩包的格式';
    if (e is ArchivePasswordException) return '这个压缩包有密码，暂时无法解压';
    if (e is ArchiveLimitException) {
      return '压缩包解压后体积太大，已停止（单个文件不能超过 ${_fmtSize(maxEntryBytes)}）';
    }
    if (e is ArchiveChecksumException || e is ArchiveMacException) {
      return '压缩包数据校验没通过，文件可能已经损坏了';
    }
    if (e is ArchiveException) {
      return '这个压缩包可能已经损坏，或者格式不太对，解压失败';
    }
    if (e is FileSystemException) {
      return '读写文件失败，可能是手机存储空间不够，或者没有保存权限';
    }
    if (e is MissingPluginException) {
      return '当前版本还不支持这种格式，请更新 App 后再试';
    }
    if (e is PlatformException) return _nativeMessage(e);
    if (e is OutOfMemoryError) return '压缩包太大，手机内存不够，解压失败了';
    if (e is FormatException) return '这个压缩包可能已经损坏，或者格式不太对，解压失败';
    final text = e.toString();
    if (_hasChinese(text)) return text;
    return '解压失败，请稍后重试；如果一直失败，可以先用压缩软件把文件转成 zip 再试';
  }
}

enum _Kind { zip, tar, compressed, sevenZip, rar }

/// 带中文提示的内部异常。
class _UnzipFailure implements Exception {
  final String message;

  const _UnzipFailure(this.message);

  @override
  String toString() => message;
}
