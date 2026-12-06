import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app/theme.dart';
import '../models/compress_record.dart';
import '../providers/compress_state.dart';
import '../providers/settings_state.dart';
import '../widgets/brand_header.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _cacheSize = 0;
  static final _fontOptions = {0.9: '小', 1.0: '标准', 1.15: '大', 1.3: '特大'};

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  Future<void> _loadCache() async {
    final s = await compressState.cacheSize();
    if (mounted) setState(() => _cacheSize = s);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
          children: [
            BrandHeader(subtitle: '设置'),
            const SizedBox(height: 14),
            _group(context, '外观', [
              ValueListenableBuilder<ThemeMode>(
                valueListenable: themeMode,
                builder: (_, mode, _) => _tile(
                  '深色模式',
                  trailingWidget: Switch(
                    value: mode == ThemeMode.dark,
                    onChanged: (v) => themeMode.value = v ? ThemeMode.dark : ThemeMode.light,
                  ),
                ),
              ),
              _tile(
                '字体大小',
                trailingWidget: DropdownButtonHideUnderline(
                  child: DropdownButton<double>(
                    value: _fontOptions[settings.fontScale] != null ? settings.fontScale : 1.0,
                    borderRadius: BorderRadius.circular(12),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    icon: const Icon(Icons.keyboard_arrow_down_outlined, size: 22),
                    style: TextStyle(fontSize: 14, color: Theme.of(context).textTheme.bodyLarge!.color!.withValues(alpha: 0.7)),
                    dropdownColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                    items: [
                      for (final e in _fontOptions.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => settings.setFontScale(v ?? 1.0),
                  ),
                ),
              ),
            ]),
            _group(context, '压缩', [
              _tile('默认压缩比例', trailing: '${(settings.defaultRatio * 100).round()}%', onTap: _pickRatio),
              _tile('视频默认分辨率', trailing: settings.videoRes, onTap: _pickVideoRes),
              _tile('打包格式', trailingWidget: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: settings.archiveFormat,
                  borderRadius: BorderRadius.circular(12),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  icon: const Icon(Icons.keyboard_arrow_down_outlined, size: 22),
                  style: TextStyle(fontSize: 14, color: Theme.of(context).textTheme.bodyLarge!.color!.withValues(alpha: 0.7)),
                  dropdownColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                  items: const [
                    DropdownMenuItem(value: 'zip', child: Text('ZIP')),
                    DropdownMenuItem(value: '7z', child: Text('7Z')),
                  ],
                  onChanged: (v) => settings.setArchiveFormat(v ?? 'zip'),
                ),
              )),
              _tile('压缩后保留原文件',
                  trailingWidget: Switch(
                    value: settings.keepOriginal,
                    onChanged: (v) => settings.setKeepOriginal(v),
                  )),
            ]),
            _group(context, '文件', [
              _tile('输出位置', trailing: '下载/Dimini', onTap: _showOutputInfo),
              _tile('清除缓存', trailing: formatSize(_cacheSize), onTap: _clearCache),
            ]),
            _group(context, '关于', [
              _tile('关于我们', onTap: _showAboutUs),
              _tile('隐私说明', onTap: _showPrivacy),
              _tile('版本', trailing: '1.0.0', onTap: _showVersion),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _pickRatio() async {
    var v = settings.defaultRatio;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('默认压缩比例'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${(v * 100).round()}%', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
              Slider(
                value: v,
                min: 0.1,
                divisions: 9,
                label: '${(v * 100).round()}%',
                onChanged: (x) => setState(() => v = x),
              ),
              const Text('每次打开软件时压缩比例默认用这个值', style: TextStyle(fontSize: 12)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
          ],
        ),
      ),
    );
    if (ok == true) await settings.setDefaultRatio(v);
  }

  Future<void> _pickVideoRes() async {
    final ok = await showDialog<String>(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('视频默认分辨率上限'),
        children: [
          for (final r in ['1080p', '720p', '480p'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, r),
              child: Row(
                children: [
                  Expanded(child: Text(r)),
                  if (settings.videoRes == r) const Icon(Icons.check, color: DiminiColors.green),
                ],
              ),
            ),
        ],
      ),
    );
    if (ok != null) await settings.setVideoRes(ok);
  }

  Future<void> _showOutputInfo() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('输出位置'),
        content: const Text(
          '压缩结果先保存在软件内部。点“保存到手机”后会复制到手机的「下载/Dimini」文件夹，'
          '在文件管理器里就能看到；原文件不会被改动。',
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
      ),
    );
  }

  Future<void> _clearCache() async {
    await _loadCache();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除缓存'),
        content: Text('将删除 ${formatSize(_cacheSize)} 的临时文件，不影响压缩结果和历史记录。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('清除')),
        ],
      ),
    );
    if (ok == true) {
      await compressState.clearCache();
      await _loadCache();
    }
  }

  Future<void> _showPrivacy() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('隐私说明'),
        content: const Text('Dimini 完全在本地工作：文件压缩都在你的手机上完成，不上传任何内容，'
            '也不需要网络权限。历史记录只保存在软件内部，可以随时删除。'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
      ),
    );
  }

  static const _feedbackEmail = '2529921195@qq.com';

  /// 复制反馈邮箱：点了就把邮箱写进剪贴板，并弹一条 0.75 秒的"复制成功"。
  Future<void> _copyEmail(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: _feedbackEmail));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('复制成功'),
        duration: Duration(milliseconds: 750),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showAboutUs() async {
    final fg = Theme.of(context).textTheme.bodyLarge!.color ?? Colors.black87;
    final brand = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF4CC38A)
        : const Color(0xFF067945);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('关于我们'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('一位默默无闻的中北大学学生罢了', style: TextStyle(fontSize: 15)),
            const SizedBox(height: 14),
            Text('如有反馈，请发送意见到我邮箱',
                style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.7))),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    _feedbackEmail,
                    style: TextStyle(fontSize: 14, color: brand, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _copyEmail(dialogContext),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('复制', style: TextStyle(fontSize: 13)),
                  style: TextButton.styleFrom(foregroundColor: brand, visualDensity: VisualDensity.compact),
                ),
              ],
            ),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('知道了'))],
      ),
    );
  }

  Future<void> _showVersion() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Dimini'),
        content: const Text('版本 1.0.0\n本地文件压缩工具'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
      ),
    );
  }

  Widget _group(BuildContext context, String title, List<Widget> children) {
    final fg = Theme.of(context).textTheme.bodyLarge!.color!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title, style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5))),
        ),
        Container(
          decoration: BoxDecoration(
            color: (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFC4C4C4)).withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(children: children),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _tile(String title, {String? trailing, Widget? trailingWidget, VoidCallback? onTap}) {
    return ListTile(
      title: Text(title, style: const TextStyle(fontSize: 16)),
      onTap: onTap,
      trailing: trailingWidget ??
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(trailing ?? '',
                  style: TextStyle(fontSize: 14, color: Theme.of(context).textTheme.bodyLarge!.color!.withValues(alpha: 0.5))),
              if (onTap != null) const Icon(Icons.chevron_right),
            ],
          ),
    );
  }
}
