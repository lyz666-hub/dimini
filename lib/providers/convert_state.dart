import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/compress_record.dart';
import '../services/convert_service.dart';
import 'compress_state.dart';

class ConvertState extends ChangeNotifier {
  final _service = ConvertService();
  String outputDir = '';
  bool running = false;
  String status = '';
  String error = '';
  String lastOutput = '';

  Future<void> init() async {
    final doc = await getApplicationDocumentsDirectory();
    outputDir = p.join(doc.path, 'converted');
    Directory(outputDir).createSync(recursive: true);
  }

  Future<bool> run(List<String> inputs, ConvertTarget target, {String imageFormat = 'jpg', String pptxMode = 'layout'}) async {
    if (running) return false;
    running = true;
    error = '';
    lastOutput = '';
    status = '准备中…';
    notifyListeners();
    try {
      lastOutput = await _service.convert(inputs, outputDir, target,
          imageFormat: imageFormat, pptxMode: pptxMode, onLog: (m) {
        status = m;
        notifyListeners();
      });
      final size = await File(lastOutput).length();
      await compressState.addRecord(CompressRecord(
        fileName: p.basename(lastOutput),
        type: 'convert',
        outputPath: lastOutput,
        originalSize: size,
        compressedSize: size,
        ratio: 1,
        createdAt: DateTime.now(),
      ));
      return true;
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      running = false;
      notifyListeners();
    }
  }

  /// 把原始输入文件交给系统分享面板（旧版 Office 文件请用户去 WPS 里另存为新格式）。
  Future<void> sharePath(String path) async {
    if (File(path).existsSync()) {
      await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
    }
  }

  Future<bool> saveLast() => compressState.saveToPhone([lastOutput]);

  Future<void> shareLast() async {
    if (lastOutput.isNotEmpty && File(lastOutput).existsSync()) {
      await SharePlus.instance.share(ShareParams(files: [XFile(lastOutput)]));
    }
  }
}

final convertState = ConvertState();
