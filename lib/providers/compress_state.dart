import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_store_plus/media_store_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:share_plus/share_plus.dart';
import '../models/compress_record.dart';
import '../services/compress_service.dart';
import 'settings_state.dart';

class PickedFile {
  final String path;
  final String name;
  final int size;
  PickedFile(this.path, this.name, this.size);
}

class CompressState extends ChangeNotifier {
  final _service = CompressService();

  final List<PickedFile> files = [];
  final List<CompressRecord> records = [];
  String outputDir = '';
  double ratio = 0.6;
  String docMode = 'zip';
  String batchMode = 'each';
  bool get hasDocument => files.any((f) => fileType(f.name) == 'document');

  bool running = false;
  double progress = 0;
  int currentIndex = 0;
  int totalCount = 0;
  String currentName = '';
  String log = '';
  String error = '';
  CompressResult? lastResult;
  List<String> lastOutputs = [];
  int lastOriginalTotal = 0;
  int lastCompressedTotal = 0;

  bool get hasFiles => files.isNotEmpty;

  Future<void> init() async {
    await settings.init();
    ratio = settings.defaultRatio;
    final doc = await getApplicationDocumentsDirectory();
    outputDir = p.join(doc.path, 'compressed');
    Directory(outputDir).createSync(recursive: true);
    final f = File(p.join(doc.path, 'history.json'));
    if (f.existsSync()) {
      try {
        final list = jsonDecode(f.readAsStringSync()) as List;
        records.addAll(list.map((e) => CompressRecord.fromJson(e)));
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _save() => saveHistory();

  Future<void> saveHistory() async {
    final doc = await getApplicationDocumentsDirectory();
    final f = File(p.join(doc.path, 'history.json'));
    await f.writeAsString(jsonEncode(records.map((e) => e.toJson()).toList()));
  }

  Future<void> pickFiles() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return;
    for (final f in picked) {
      final path = f.path;
      if (path == null) continue;
      files.add(PickedFile(path, f.name, await File(path).length()));
    }
    error = '';
    notifyListeners();
  }

  static const wechatDirs = ['/storage/emulated/0/Android/data/com.tencent.mm/MicroMsg/Download'];
  static const qqDirs = [
    '/storage/emulated/0/Android/data/com.tencent.mobileqq/Tencent/QQfile_recv',
    '/storage/emulated/0/Tencent/QQfile_recv',
  ];

  /// 哪些目录现在真的能读（安卓 11+ 对其它应用的 Android/data 有限制，能读就用软件内列表，不能就退回系统选择器）
  static List<String> readableDirs(List<String> dirs) {
    final ok = <String>[];
    for (final d in dirs) {
      try {
        if (Directory(d).listSync().isNotEmpty) ok.add(d);
      } catch (_) {}
    }
    return ok;
  }

  Future<void> addPaths(List<String> paths) async {
    for (final path in paths) {
      final f = File(path);
      if (!f.existsSync()) continue;
      if (files.any((e) => e.path == path)) continue;
      files.add(PickedFile(path, p.basename(path), await f.length()));
    }
    error = '';
    notifyListeners();
  }

  /// 接收微信 / QQ “用其他应用打开 → Dimini”的文件
  void listenSharedFiles() {
    ReceiveSharingIntent.instance.getInitialMedia().then(_acceptShared);
    ReceiveSharingIntent.instance.getMediaStream().listen(_acceptShared);
  }

  void _acceptShared(List<SharedMediaFile> list) {
    if (list.isEmpty) return;
    addPaths(list.map((e) => e.path).whereType<String>().toList());
    ReceiveSharingIntent.instance.reset();
  }

  void removeFile(PickedFile f) {
    files.remove(f);
    notifyListeners();
  }

  void setRatio(double v) {
    ratio = v;
    notifyListeners();
  }

  void setProgress(double v) {
    progress = v;
    notifyListeners();
  }

  Future<void> start() async {
    if (files.isEmpty || running) return;
    lastOutputs = [];
    running = true;
    error = '';
    progress = 0;
    currentIndex = 0;
    totalCount = files.length;
    notifyListeners();
    try {
      var totalIn = 0, totalOut = 0;
      var index = 0;
      if (batchMode == 'zip' && files.length > 1) {
        final fmt = settings.archiveFormat;
        currentName = '打包 ${files.length} 个文件';
        notifyListeners();
        final r = await _service.compressAll(
          files.map((f) => f.path).toList(),
          outputDir,
          (p) {
            progress = p;
            notifyListeners();
          },
          (m) => log = m,
          fmt,
        );
        lastOutputs.add(r.outputPath);
        totalIn = r.originalSize;
        totalOut = r.compressedSize;
        records.insert(
          0,
          CompressRecord(
            fileName: '${files.first.name} 等 ${files.length} 个文件',
            type: fmt,
            outputPath: r.outputPath,
            originalSize: r.originalSize,
            compressedSize: r.compressedSize,
            ratio: ratio,
            createdAt: DateTime.now(),
          ),
        );
      } else {
        for (final f in List<PickedFile>.from(files)) {
          currentName = f.name;
          currentIndex = index + 1;
          notifyListeners();
          final r = await _service.compress(f.path, outputDir, ratio, (p) {
            progress = (index + p) / files.length;
            notifyListeners();
          }, (m) => log = m,
              docMode: docMode,
              maxHeight: settings.maxVideoHeight,
              archiveFormat: settings.archiveFormat);
          lastOutputs.add(r.outputPath);
          totalIn += r.originalSize;
          totalOut += r.compressedSize;
          records.insert(
            0,
            CompressRecord(
              fileName: f.name,
              type: fileType(f.name),
              outputPath: r.outputPath,
              originalSize: r.originalSize,
              compressedSize: r.compressedSize,
              ratio: ratio,
              createdAt: DateTime.now(),
            ),
          );
          index++;
        }
      }
      await _save();
      lastOriginalTotal = totalIn;
      lastCompressedTotal = totalOut;
      lastResult = CompressResult('', totalIn, totalOut);
      files.clear();
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    running = false;
    progress = 0;
    notifyListeners();
  }

  Future<void> shareRecord(CompressRecord r) async {
    if (File(r.outputPath).existsSync()) {
      await SharePlus.instance.share(ShareParams(files: [XFile(r.outputPath)], text: r.fileName));
    }
  }

  Future<void> shareRecords(List<CompressRecord> list) async {
    final xs = list
        .map((r) => r.outputPath)
        .where((p) => File(p).existsSync())
        .map((p) => XFile(p))
        .toList();
    if (xs.isNotEmpty) await SharePlus.instance.share(ShareParams(files: xs));
  }

  Future<bool> saveToPhone(List<String> paths) async {
    var ok = false;
    try {
      MediaStore.ensureInitialized();
      MediaStore.appFolder = 'Dimini';
      final tmp = await getTemporaryDirectory();
      for (final src in paths) {
        if (!File(src).existsSync()) continue;
        final copy = await File(src).copy(p.join(tmp.path, p.basename(src)));
        final info = await MediaStore().saveFile(
          tempFilePath: copy.path,
          dirType: DirType.download,
          dirName: DirName.download,
        );
        if (info != null) ok = true;
        if (copy.existsSync()) copy.deleteSync();
      }
    } catch (_) {
      return false;
    }
    return ok;
  }

  Future<void> deleteRecords(List<CompressRecord> list) async {
    for (final r in list) {
      final f = File(r.outputPath);
      if (f.existsSync()) f.deleteSync();
      records.remove(r);
    }
    await _save();
    notifyListeners();
  }

  Future<int> cacheSize() async {
    final dir = await getTemporaryDirectory();
    var total = 0;
    for (final e in dir.listSync(recursive: true)) {
      if (e is File) {
        try {
          total += e.lengthSync();
        } catch (_) {}
      }
    }
    return total;
  }

  Future<void> clearCache() async {
    final dir = await getTemporaryDirectory();
    for (final e in dir.listSync()) {
      try {
        e.deleteSync(recursive: true);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> shareLast() async {
    final xs = lastOutputs.where((p) => File(p).existsSync()).map((p) => XFile(p)).toList();
    if (xs.isNotEmpty) await SharePlus.instance.share(ShareParams(files: xs));
  }

  Future<void> deleteRecord(CompressRecord r) async {
    final f = File(r.outputPath);
    if (f.existsSync()) f.deleteSync();
    records.remove(r);
    await _save();
    notifyListeners();
  }
}

final compressState = CompressState();
