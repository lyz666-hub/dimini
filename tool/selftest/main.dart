// 临时自测入口：在真机 / 模拟器上直接调用 CompressService / ConvertService，
// 用素材跑完整的压缩与格式转换矩阵，把结果写成 JSON 供外部拉取。
// 用法：flutter build apk --release --target-platform android-x64 -t tool/selftest/main.dart
// 注意：这不是产品入口，仅在测试时使用。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dimini_app/services/compress_service.dart';
import 'package:dimini_app/services/convert_service.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:flutter/widgets.dart';

const String kBase = '/storage/emulated/0/DiminiTest';

void _log(String line) {
  // ignore: avoid_print
  print('SELFTEST|$line');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(color: Color(0xFF0B2018)),
  ));
  await Future<void>.delayed(const Duration(milliseconds: 500));
  await _runAll();
}

Future<void> _runAll() async {
  final base = Directory(kBase);
  base.createSync(recursive: true);
  final jobsFile = File('$kBase/jobs.json');
  final resultsFile = File('$kBase/results.json');
  final currentFile = File('$kBase/current.txt');
  final results = <Map<String, dynamic>>[];
  try {
    if (!jobsFile.existsSync()) {
      _log('NO_JOBS');
      exit(2);
    }
    final jobs = (jsonDecode(await jobsFile.readAsString()) as List).cast<Map<String, dynamic>>();
    _log('START jobs=${jobs.length}');
    for (final job in jobs) {
      final id = job['id'] as String;
      currentFile.writeAsStringSync(id);
      final sw = Stopwatch()..start();
      final logs = <String>[];
      String? outPath;
      String? error;
      final outDir = '$kBase/out/$id';
      Directory(outDir).createSync(recursive: true);
      final inputs = (job['inputs'] as List).cast<String>();
      try {
        final abs = inputs.map((e) => e.startsWith('out/') ? '$kBase/$e' : '$kBase/in/$e').toList();
        for (final i in abs) {
          if (!File(i).existsSync()) throw Exception('missing input: $i');
        }
        final kind = job['kind'] as String;
        if (kind == 'compress') {
          final r = await CompressService().compress(
            abs.first,
            outDir,
            (job['ratio'] as num?)?.toDouble() ?? 0.6,
            (_) {},
            logs.add,
            docMode: (job['docMode'] as String?) ?? 'content',
            maxHeight: (job['maxHeight'] as num?)?.toInt() ?? 720,
            archiveFormat: (job['archiveFormat'] as String?) ?? 'zip',
          );
          outPath = r.outputPath;
        } else if (kind == 'archive') {
          final r = await CompressService().compressAll(
            abs,
            outDir,
            (_) {},
            logs.add,
            (job['archiveFormat'] as String?) ?? 'zip',
          );
          outPath = r.outputPath;
        } else if (kind == 'batch') {
          // 多文件批量压缩（逐个处理），用来验证"多选文件 → 逐个压缩"这条链路
          final svc = CompressService();
          final outs = <String>[];
          for (final f in abs) {
            final r = await svc.compress(
              f,
              outDir,
              (job['ratio'] as num?)?.toDouble() ?? 0.6,
              (_) {},
              logs.add,
              docMode: (job['docMode'] as String?) ?? 'content',
              maxHeight: (job['maxHeight'] as num?)?.toInt() ?? 720,
              archiveFormat: (job['archiveFormat'] as String?) ?? 'zip',
            );
            outs.add(r.outputPath);
          }
          outPath = outs.join(';');
        } else if (kind == 'convert') {
          outPath = await ConvertService().convert(
            abs,
            outDir,
            ConvertTargets.byId(job['target'] as String),
            imageFormat: (job['imageFormat'] as String?) ?? 'jpg',
            pptxMode: (job['pptxMode'] as String?) ?? 'layout',
            onLog: logs.add,
          );
        } else if (kind == 'renderpdf') {
          // 把 PDF 每页渲染成 PNG，用于肉眼校验字形是否正确（不是方块/空白）
          final pdf = Pdf();
          try {
            final src = MemorySource(Uint8List.fromList(await File(abs.first).readAsBytes()));
            final count = (await pdf.info(PdfInput(src))).pageCount;
            outPath = '$outDir/page1.png';
            for (var i = 0; i < count; i++) {
              final bmp = await pdf.readOnce(PdfInput(src)).bitmap(i, size: const PdfRenderSize.dpi(110));
              final p = '$outDir/page${i + 1}.png';
              await File(p).writeAsBytes(bmp.bytes, flush: true);
              logs.add('page${i + 1}: ${bmp.width}x${bmp.height}');
            }
          } finally {
            pdf.dispose();
          }
        } else if (kind == 'formats') {
          // 对比 5 种文本抽取格式的输出，用来决定 PDF→Word 的结构重建策略
          final pdf = Pdf();
          try {
            final src = MemorySource(Uint8List.fromList(await File(abs.first).readAsBytes()));
            outPath = outDir;
            for (final f in PdfExtractionFormat.values) {
              try {
                final t = await pdf.readOnce(PdfInput(src)).text(format: f);
                final pipes = RegExp(r'\|').allMatches(t).length;
                final gaps = RegExp(r'  +').allMatches(t).length;
                logs.add('${f.name}: len=${t.length} pipes=$pipes doublespace=$gaps');
                await File('$outDir/${f.name}.txt').writeAsString(t);
              } catch (e) {
                logs.add('${f.name}: ERROR $e');
              }
            }
          } finally {
            pdf.dispose();
          }
        } else if (kind == 'sleep') {
          await Future<void>.delayed(Duration(milliseconds: (job['ms'] as num?)?.toInt() ?? 1000));
        } else {
          throw Exception('unknown kind: $kind');
        }
      } catch (e) {
        error = e.toString();
      }
      sw.stop();
      var inBytes = 0;
      for (final i in inputs) {
        final f = File('$kBase/in/$i');
        if (f.existsSync()) inBytes += f.lengthSync();
      }
      var outBytes = 0;
      if (outPath != null) {
        final f = File(outPath);
        if (f.existsSync()) outBytes = f.lengthSync();
      }
      final ok = error == null && outPath != null && outBytes > 0;
      results.add({
        'id': id,
        'kind': job['kind'],
        'target': job['target'],
        'inputs': inputs,
        'ok': ok,
        'outPath': outPath,
        'inBytes': inBytes,
        'outBytes': outBytes,
        'ms': sw.elapsedMilliseconds,
        'logs': logs.length > 40 ? logs.sublist(logs.length - 40) : logs,
        'error': error,
      });
      await resultsFile.writeAsString(jsonEncode(results));
      _log('JOB|$id|$ok|$inBytes|$outBytes|${sw.elapsedMilliseconds}ms|${error ?? ''}');
    }
    final okCount = results.where((r) => r['ok'] == true).length;
    _log('DONE total=${results.length} ok=$okCount fail=${results.length - okCount}');
    currentFile.writeAsStringSync('');
  } catch (e, st) {
    _log('FATAL|$e|$st');
  }
  exit(0);
}
