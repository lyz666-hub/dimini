# Dimini v1.0.0

第一个正式版本：**本地压缩 + 格式转换 + 解压**，全程离线，不联网、不上传、不需要账号。

## 功能

**压缩**
- 图片（jpg/png/webp/gif/bmp/heic）、视频（mp4/mov/mkv/avi…）、音频（mp3/wav/flac/aac/m4a/ogg）、文档（PDF/Word/PPT/Excel/其他打包）
- 压缩比例可调；多文件「逐个压缩」或「打包成一个 ZIP」
- PDF 真压缩（重采样内部图片）；34MB/300 页 PDF 从卡死 >30 秒优化到 9.2 秒（后台 isolate + 无损重压）
- 视频/音频按源码率自适应码率，不会越压越大；压不动时保留原文件

**格式转换**
- PDF → Word：按文字坐标重建（含无边框表格、表头），扫描件走设备端中文 OCR
- Word / PPT / Excel → PDF：自研排版渲染器，嵌入中文字体，支持占位符几何、母版装饰、渐变、阴影、表格、图片、分组形状
- 不支持的图片格式（EMF/WMF 等）自动转 PNG 或跳过，不再出现英文报错
- PDF ↔ PPT（版式保真 / 文字可编辑）、PDF → Excel、图片 → PDF、图片换格式、视频 → MP4、音频 → MP3
- 旧版 `.doc/.xls/.ppt` 给出中文引导（用其他应用打开 → 另存为新格式）；若 `.ppt` 实际是 OOXML 则直接转换

**解压**
- zip / 7z / rar / tar / gz / tgz / bz2 / xz / zst / jar / apk
- 解压后可查看、单个/批量/全部保存；历史页新增「解压」分类

**交互**
- 长按文件卡片拖到转换/解压模块松手即执行，拖到屏幕边缘自动滚动
- 历史多选时系统返回键退出选择、下拉刷新、按类型筛选、批量删除/分享
- 保存到本地修复：不再误报"请用转发功能保存"
- 启动页与图标按墨迹紧裁，精确居中

## 安装

| ABI | 适用 |
| --- | --- |
| `app-arm64-v8a-release.apk` | 绝大多数安卓手机（首选） |
| `app-armeabi-v7a-release.apk` | 很老的 32 位设备 |
| `app-x86_64-release.apk` | 模拟器 / x86 平板 |

要求 Android 7.0+（推荐 13+）。

## 已知限制

- 旧版 Office 二进制（OLE）端上没有排版引擎，需要先用 WPS/Office 另存为新格式
- PDF → Word 的复杂版式（多栏、浮动图）只能近似还原
- 纯文字 PDF 压缩体积几乎不变
- RAR 解压依赖 junrar（UnRAR License，与 GPL-3.0 不兼容），详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

## 构建

```bash
flutter pub get
flutter build apk --release --split-per-abi
```

详见 [README](README.md) 与 [docs/](docs/)。
