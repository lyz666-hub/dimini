# Dimini

本地文件压缩 + 格式转换，全部在手机上完成，不上传任何文件。

Android（Flutter）应用，支持安卓 13 及以上系统，跟随系统深浅色。

## 功能

**压缩**
- 图片（jpg / png / webp / gif）、视频（mp4 / mov / mkv …）、音频（mp3 / wav / flac …）、文档（pdf / docx / pptx / xlsx / md 等）
- 压缩比例可调，多文件可逐个压缩或打包成 ZIP / 7Z
- PDF 真压缩（重新采样图片）、Office 文档解包压图、视频按分辨率重编码

**格式转换**
- PDF ↔ Word / PPT / Excel；图片 → PDF（可调顺序）；图片换格式；视频 → MP4；音频 → MP3
- 扫描版 PDF 转 Word 自带中文 OCR（设备端 ML Kit，离线）

**文件来源**
- 本地文件、系统选择器
- 微信 / QQ「用其他应用打开 → Dimini」直接接收
- 内置查看器：图片 / 视频 / 音频 / PDF / Office / 文本

**历史记录**
- 按日期分组，最新在上
- 年 / 月 / 日滚轮按日期筛选
- 按文件名搜索，按类型筛选（图片 / 视频 / 音频 / 文档 / 转换）
- 左滑删除，点开预览或分享

## 截图

| 首页 | 历史记录 | 按日期查看（深色） |
| --- | --- | --- |
| ![](screenshots/home.png) | ![](screenshots/history.png) | ![](screenshots/date_dark.png) |

## 构建

需要 Flutter 3.50+、JDK 17、Android SDK（compileSdk 37）。

```bash
flutter pub get
flutter build apk --release --split-per-abi
```

产物在 `build/app/outputs/flutter-apk/`，按 arm64-v8a / armeabi-v7a / x86_64 拆分。

发布签名：在 `android/key.properties` 里填自己的密钥（格式见 `android/app/build.gradle.kts`），该文件已被 `.gitignore` 忽略；没有签名文件时退回 debug 签名。

## 技术栈

Flutter · FFmpeg（ffmpeg_kit_flutter_new_min_gpl）· pdf_manipulator · archive（ZIP / 7Z）· ML Kit 文字识别（中文）· receive_sharing_intent · permission_handler

## 许可证

- 代码：[GPL-3.0](LICENSE)（因为 FFmpeg 使用 GPL 构建，整个应用按 GPL-3.0 发布）
- 品牌字体「马善政楷书」：[SIL Open Font License 1.1](assets/fonts/OFL.txt)
