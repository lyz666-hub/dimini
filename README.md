# Dimini

把文件变小一点，顺便换个格式。**全部在你的手机上完成**，不联网、不上传、不要账号。

Android（Flutter）应用，支持 Android 7.0+（首选 Android 13+），跟随系统深浅色。

## 功能

**压缩**
- 图片：jpg / png / webp / gif / bmp / heic（GIF 走调色板优化，压不动时自动保留原图）
- 视频：mp4 / mov / mkv / avi … 按时长与源码率自适应码率，10 分钟以内用 medium 档编码
- 音频：mp3 / wav / flac / aac / m4a / ogg（按源码率自适应码率）
- 文档：PDF 真压缩（重新采样内部图片，大文件用无损重压）、Office 文档解包压图、其余打包成 ZIP / 7Z
- 压缩比例可调；多文件可「逐个压缩」或「打包成一个 ZIP」
- 压完比原图还大的情况会自动保留原文件，不做无意义的"压缩"

**格式转换**
- PDF → Word：优先按文字坐标重建（标题/正文/表格都能还原，含无边框表格）；扫描件走设备端中文 OCR；再退回引擎转换
- Word / PPT / Excel → PDF：自研排版渲染器（嵌入思源/Droid 中文 + DejaVu 西文字体），不依赖系统 Office 引擎
  - 支持占位符几何继承、母版装饰图/渐变色块/阴影、表格、图片、分组形状
  - 遇到不支持的图片格式（EMF/WMF 等）自动转 PNG 或跳过，不报英文错误
- PDF ↔ PPT：版式保真（每页渲染成图片铺满幻灯片）/ 文字可编辑（按页抽取文字重新排版）
- PDF → Excel、Excel → PDF、PPT → PDF 同理
- 图片 → PDF（可调顺序）、图片换格式、视频 → MP4、音频 → MP3

**解压**
- zip / 7z / rar / tar / gz / tgz / bz2 / xz / zst / jar / apk 等
- 解压后可逐个查看、单个/批量保存到「下载/Dimini」，也可以一键全部保存
- 解压记录会进历史，历史页新增「解压」分类

**导入与查看**
- 本地文件选择器；任意 App「用其他应用打开 → Dimini」直接接收（微信 / QQ / 文件管理器都行）
- 长按文件卡片拖到下方的转换 / 解压模块松手即开始（拖到屏幕边缘会自动滚动）
- 内置查看器：图片 / 视频 / 音频 / PDF / Office / 文本 / 压缩包

**历史记录**
- 按日期分组、最新在上，下拉刷新；年/月/日滚轮筛日期，按文件名搜索，按类型筛选（图片 / 视频 / 音频 / 文档 / 转换 / 解压）
- 长按多选（系统返回键即退出多选）、批量删除、批量分享、重新保存
- 记录原子写入并逐条容错，单条坏数据不会拖垮整份历史

**关于**
- 设置 → 关于我们，反馈邮箱可一键复制

## 截图

| 首页 | 压缩结果 | 格式转换 |
| --- | --- | --- |
| ![](screenshots/home.png) | ![](screenshots/result.png) | ![](screenshots/convert.png) |

| 解压模块 | 解压结果 | 历史记录 |
| --- | --- | --- |
| ![](screenshots/unzip.png) | ![](screenshots/unzip_result.png) | ![](screenshots/history.png) |

| 关于（邮箱复制） | 新图标 |
| --- | --- |
| ![](screenshots/about.png) | ![](screenshots/icon.png) |

## 构建

需要 Flutter 3.50+、JDK 17、Android SDK（compileSdk 37）。

```bash
flutter pub get
flutter build apk --release --split-per-abi
```

产物在 `build/app/outputs/flutter-apk/`，按 arm64-v8a / armeabi-v7a / x86_64 拆分。

发布签名：在 `android/key.properties` 里填自己的密钥（格式见 `android/app/build.gradle.kts`），该文件已被 `.gitignore` 忽略；没有签名文件时退回 debug 签名。

> 提示：`pdf_manipulator` 的原生引擎需要预编译库，首次构建会自动从 GitHub Releases 下载；国内网络可先按 `docs/部署记录.md` 的方式手动放入 hook 缓存（见"文档"一节）。

## 项目结构

```
lib/
├── main.dart                   入口、主题、启动页装配
├── models/                     数据模型（压缩记录等）
├── pages/                      首页、历史、设置、查看器、解压、日期筛选
├── providers/                  状态（压缩 / 转换 / 设置）
├── services/                   压缩、转换、Office→PDF 渲染、PDF 处理、解压、历史存储
└── widgets/                    卡片、拖拽、弹层等组件
android/
├── app/src/main/kotlin/        MainActivity（PDF 坐标通道）、ArchiveBridge（7z/rar 通道）
└── app/src/main/res/           图标、启动页、颜色
tool/selftest/                  无 UI 自测入口：批量跑压缩/转换矩阵并输出 JSON
test/                           单元测试（Markdown→Word、Office 渲染、解压）
screenshots/                    README 用截图
docs/                          部署记录与测试报告
```

## 技术栈

Flutter · FFmpeg（ffmpeg_kit_flutter_new_converter_gpl）· pdf_manipulator（PDF 引擎）· pdfbox-android（PDF 文字坐标）· archive / commons-compress / xz / junrar（压缩包）· dart_pdf（Office→PDF 排版）· ML Kit 文字识别（中文 OCR）· media_store_plus · receive_sharing_intent

## 已知限制

- **旧版 Office 二进制**（`.doc/.xls/.ppt`，OLE 格式）端上没有排版引擎：会提示用 WPS / Office 另存为新格式再转；若 `.ppt` 实际是 OOXML（常见于改了后缀的课件）则能直接转换
- PDF → Word 的复杂版式（多栏、浮动图）只能近似还原，表格识别依赖文字坐标
- 纯文字 PDF 的"压缩"体积几乎不变（没有可重压的图片）
- GIF 压缩收益有限，压不动时保留原图
- RAR 解压依赖 junrar（见下方许可证说明）

## 文档

- [部署记录](docs/部署记录.md)：从零把这套环境跑起来的步骤（含离线预编译库播种）
- [测试报告](docs/测试报告.md)：功能矩阵、真机验证与修复记录

## 贡献

欢迎提 Issue / PR。提交前请跑：

```bash
flutter analyze
flutter test
```

## 许可证

- 应用代码：[GPL-3.0](LICENSE)。因为 FFmpeg 使用 GPL 构建（converter-gpl 变体），整个应用按 GPL-3.0 发布。
- 品牌字体「马善政楷书」：SIL Open Font License 1.1（[OFL.txt](assets/fonts/OFL.txt)）
- 其他第三方组件的许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

> ⚠️ 注意：**RAR 解压依赖 `junrar`，它是 UnRAR License，与 GPL-3.0 不兼容**。如果你要严格按 GPL 分发，请移除 `com.github.junrar:junrar` 与 `ArchiveBridge` 里的 RAR 分支（zip/tar/7z 不受影响）。
