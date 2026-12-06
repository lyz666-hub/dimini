import 'dart:io';

import 'package:dimini_app/services/unzip_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('extract real zip (debug)', () async {
    const src = r'C:\Users\25299\Desktop\软件测试素材\2413041618李雨泽实验报告.zip';
    final out = Directory.systemTemp.createTempSync('unzip_test_').path;
    try {
      final result = await UnzipService.extractAll(
        src,
        out,
        onProgress: (p) {},
        onLog: (l) => print('LOG $l'),
      );
      print('OK entries=${result.entries.length} bytes=${result.totalBytes} dir=${result.dir}');
      for (final e in result.entries.take(3)) {
        print('  ${e.name} ${e.size}');
      }
    } catch (e, st) {
      print('FAIL ${e.runtimeType} $e');
      print(st.toString().split('\n').take(8).join('\n'));
    }
  });
}
