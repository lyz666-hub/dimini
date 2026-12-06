import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dimini_app/services/unzip_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('zip：解压出全部条目并保持目录结构', () async {
    final tmp = Directory.systemTemp.createTempSync('dimini_zip_src_');
    final zip = Archive();
    zip.addFile(ArchiveFile.string('a.txt', 'hello 你好'));
    zip.addFile(ArchiveFile.string('sub/b.pdf', 'PDF-DATA'));
    final bytes = ZipEncoder().encode(zip);
    final archivePath = '${tmp.path}/sample.zip';
    File(archivePath).writeAsBytesSync(bytes);

    final outDir = Directory.systemTemp.createTempSync('dimini_zip_out_').path;
    final result = await UnzipService.extractAll(archivePath, outDir);

    expect(result.entries.length, 2);
    expect(File('$outDir/a.txt').readAsStringSync(), 'hello 你好');
    expect(File('$outDir/sub/b.pdf').existsSync(), isTrue);
    expect(result.totalBytes, greaterThan(0));
  });

  test('supports()：识别常见压缩包后缀', () {
    expect(UnzipService.supports('x.zip'), isTrue);
    expect(UnzipService.supports('x.7z'), isTrue);
    expect(UnzipService.supports('x.tar.gz'), isTrue);
    expect(UnzipService.supports('x.docx'), isFalse);
  });
}
