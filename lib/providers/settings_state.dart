import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class SettingsState extends ChangeNotifier {
  double defaultRatio = 0.6;
  String videoRes = '720p';
  bool keepOriginal = true;
  double fontScale = 1.0;
  String archiveFormat = 'zip';

  int get maxVideoHeight => switch (videoRes) {
        '1080p' => 1080,
        '480p' => 480,
        _ => 720,
      };

  Future<void> init() async {
    final doc = await getApplicationDocumentsDirectory();
    final f = File(p.join(doc.path, 'settings.json'));
    if (f.existsSync()) {
      try {
        final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        defaultRatio = ((j['defaultRatio'] as num?)?.toDouble() ?? 0.6).clamp(0.1, 1.0);
        videoRes = j['videoRes'] as String? ?? '720p';
        keepOriginal = j['keepOriginal'] as bool? ?? true;
        fontScale = ((j['fontScale'] as num?)?.toDouble() ?? 1.0).clamp(0.8, 1.4);
        archiveFormat = j['archiveFormat'] == '7z' ? '7z' : 'zip';
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _save() async {
    final doc = await getApplicationDocumentsDirectory();
    final f = File(p.join(doc.path, 'settings.json'));
    await f.writeAsString(jsonEncode({
      'defaultRatio': defaultRatio,
      'videoRes': videoRes,
      'keepOriginal': keepOriginal,
      'fontScale': fontScale,
      'archiveFormat': archiveFormat,
    }));
  }

  Future<void> setArchiveFormat(String v) async {
    archiveFormat = v;
    notifyListeners();
    await _save();
  }

  Future<void> setFontScale(double v) async {
    fontScale = v;
    notifyListeners();
    await _save();
  }

  Future<void> setDefaultRatio(double v) async {
    defaultRatio = v;
    notifyListeners();
    await _save();
  }

  Future<void> setVideoRes(String v) async {
    videoRes = v;
    notifyListeners();
    await _save();
  }

  Future<void> setKeepOriginal(bool v) async {
    keepOriginal = v;
    notifyListeners();
    await _save();
  }
}

final settings = SettingsState();
