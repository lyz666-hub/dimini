# 第三方组件与许可证

本应用按 **GPL-3.0** 发布（原因：FFmpeg 使用 GPL 变体）。下表列出直接依赖及其许可证。

## Dart / Flutter 依赖

| 组件 | 版本 | 许可证 | 用途 |
| --- | --- | --- | --- |
| [pdf_manipulator](https://pub.dev/packages/pdf_manipulator) | 6.0.4 | MIT | PDF 渲染 / 抽取文字 / 压缩 / 转 Office（原生引擎） |
| [archive](https://pub.dev/packages/archive) | 4.7.1 | MIT | ZIP / 7Z / TAR 读写 |
| [pzip](https://pub.dev/packages/pzip) | - | MIT | 并行 ZIP 写入 |
| [ffmpeg_kit_flutter_new_converter_gpl](https://pub.dev/packages/ffmpeg_kit_flutter_new_converter_gpl) | 1.0.0 | LGPL-3.0（包装层）· 内含 **GPLv3** 的 ffmpeg-kit converter-gpl | 音视频转码 / 抽帧 / 音频编码（lame、libvorbis、x264） |
| [media_store_plus](https://pub.dev/packages/media_store_plus) | 0.1.3 | MIT | 保存到系统「下载」 |
| [receive_sharing_intent](https://pub.dev/packages/receive_sharing_intent) | 1.9.0 | Apache-2.0 | 接收其他 App 分享的文件 |
| [file_picker](https://pub.dev/packages/file_picker) | 13.4.1 | MIT | 系统文件选择器 |
| [google_mlkit_text_recognition](https://pub.dev/packages/google_mlkit_text_recognition) | 1.0.3 | MIT（插件包装层）· ML Kit 本体为 Google 闭源 SDK（免费使用） | 扫描件 OCR |
| [share_plus](https://pub.dev/packages/share_plus) | - | BSD-3-Clause | 分享 / 转发 |
| [flutter_image_compress](https://pub.dev/packages/flutter_image_compress) | - | MIT | 图片压缩（内含 libwebp / libjpeg-turbo） |
| [pdf](https://pub.dev/packages/pdf) | 3.13.1 | Apache-2.0 | 自研 Office→PDF 排版（dart_pdf） |
| [xml](https://pub.dev/packages/xml) | 7.0.1 | MIT | 解析 OOXML |
| [video_player](https://pub.dev/packages/video_player) / [audioplayers](https://pub.dev/packages/audioplayers) | - | BSD-3-Clause / MIT | 内置查看器播放 |
| [flutter_svg](https://pub.dev/packages/flutter_svg) | - | MIT | SVG 预览 |

## Android 原生依赖

| 组件 | 版本 | 许可证 | 用途 |
| --- | --- | --- | --- |
| [pdfbox-android](https://github.com/TomRoush/PdfBox-Android) | 2.0.27.0 | Apache-2.0 | 取 PDF 文字坐标（重建 Word 表格） |
| [Apache Commons Compress](https://commons.apache.org/proper/commons-compress/) | 1.21 | Apache-2.0 | 7Z / TAR 解压 |
| [org.tukaani:xz](https://tukaani.org/xz/java.html) | 1.9 | Public Domain | XZ / LZMA 解压 |
| [junrar](https://github.com/junrar/junrar) | 7.5.5 | **UnRAR License**（与 GPL 不兼容，见下） | RAR 解压 |
| ML Kit（com.google.mlkit:text-recognition-chinese） | - | Google 服务条款 | 中文 OCR |

## 字体

| 字体 | 许可证 | 文件 |
| --- | --- | --- |
| 马善政楷书（品牌字标原型） | SIL Open Font License 1.1 | `assets/fonts/MaShanZheng-Regular.ttf`、`assets/fonts/OFL.txt` |
| Droid Sans Fallback（PDF 中文嵌入） | Apache-2.0 | `assets/fonts/DroidSansFallback.ttf` |
| DejaVu Sans / Bold（PDF 西文嵌入） | Bitstream Vera + DejaVu 许可 | `assets/fonts/DejaVuSans*.ttf`、`assets/fonts/DejaVu-LICENSE.txt` |
| STXingkai（旧版字标，已不再使用） | 系统随附字体，未再分发 | - |

## ⚠️ 关于 junrar（RAR 支持）

`junrar` 采用 **UnRAR License**：允许查看源码、允许用于解压 RAR，但**带有额外限制**（例如禁止用其代码实现 RAR 压缩器），因此 **与 GPL-3.0 不兼容**。

这意味着：如果把包含 junrar 的版本作为 GPL-3.0 软件分发，存在许可证冲突。可选做法：

1. **严格 GPL 分发（推荐）**：移除 `com.github.junrar:junrar` 依赖与 `ArchiveBridge` 中的 RAR 分支，RAR 文件提示"请先用其他软件转成 ZIP"。zip / tar / 7z / gz / xz / zst 全部不受影响。
2. 保留 RAR 支持，但在发布说明中明确"含非自由组件"，并接受它不算严格意义的开源发行。

如需方案 1，改动点很小（`android/app/build.gradle.kts` 一行依赖 + `ArchiveBridge.kt` 一个 when 分支 + `UnzipService.supportedExts` 去掉 `rar`）。
