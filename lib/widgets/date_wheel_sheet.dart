// ignore_for_file: deprecated_member_use
import 'package:flutter/cupertino.dart';
import 'package:material_ui/material_ui.dart';

/// 年 / 月 / 日三个竖向小滚轮，底部弹层，跟随软件深浅色；只能选到今天
class DateWheelSheet extends StatefulWidget {
  final DateTime? initial;
  final int minYear;
  const DateWheelSheet({super.key, this.initial, required this.minYear});

  /// 返回 null 表示用户点了“不限日期”
  static Future<DateTime?> pick(BuildContext context, {DateTime? initial, int minYear = 2020}) =>
      showModalBottomSheet<DateTime>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        builder: (_) => DateWheelSheet(initial: initial, minYear: minYear),
      );

  @override
  State<DateWheelSheet> createState() => _DateWheelSheetState();
}

class _DateWheelSheetState extends State<DateWheelSheet> {
  static const _extent = 44.0;
  static const _height = 152.0;
  final now = DateTime.now();
  late final DateTime _init = widget.initial ?? now;
  late final _yearCtrl = FixedExtentScrollController(initialItem: _init.year - widget.minYear);
  late final _monthCtrl = FixedExtentScrollController(initialItem: _init.month - 1);
  late final _dayCtrl = FixedExtentScrollController(initialItem: _init.day - 1);
  late int _year = _init.year;
  late int _month = _init.month;
  late int _day = _init.day;

  int get _maxYear => now.year;
  bool get _isThisYear => _year == now.year;
  int get _maxMonth => _isThisYear ? now.month : 12;
  bool get _isThisMonth => _isThisYear && _month == now.month;
  int get _maxDay => _isThisMonth ? now.day : DateTime(_year, _month + 1, 0).day;

  @override
  void dispose() {
    _yearCtrl.dispose();
    _monthCtrl.dispose();
    _dayCtrl.dispose();
    super.dispose();
  }

  void _onYear(int i) {
    setState(() => _year = widget.minYear + i);
    _clamp(_monthCtrl, _maxMonth, 1);
  }

  void _onMonth(int i) {
    setState(() => _month = i + 1);
    _clamp(_dayCtrl, _maxDay, 1);
  }

  void _onDay(int i) => setState(() => _day = i + 1);

  /// 年 / 月变化后，把后面的滚轮夹回可选范围（不能超过今天）
  void _clamp(FixedExtentScrollController ctrl, int max, int min) {
    if (_dayCtrl.hasClients && ctrl.selectedItem + 1 > max) {
      ctrl.animateToItem(max - 1, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Colors.black87;
    final muted = fg.withValues(alpha: 0.5);
    final brand = isDark ? const Color(0xFF4CC38A) : const Color(0xFF067945);
    final card = (isDark ? const Color(0xFF2C2C2C) : const Color(0xFFEAEAEA)).withValues(alpha: 0.7);
    final textStyle = TextStyle(fontSize: 23, fontWeight: FontWeight.w400, color: fg);

    Widget wheel(FixedExtentScrollController ctrl, int count, String Function(int) label, ValueChanged<int> onChanged) {
      return SizedBox(
        height: _height,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: _extent,
              decoration: BoxDecoration(
                color: brand.withValues(alpha: isDark ? 0.22 : 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: brand.withValues(alpha: 0.6)),
              ),
            ),
            CupertinoPicker(
              scrollController: ctrl,
              itemExtent: _extent,
              selectionOverlay: const SizedBox.shrink(),
              magnification: 1.0,
              squeeze: 1.0,
              diameterRatio: 10,
              backgroundColor: Colors.transparent,
              onSelectedItemChanged: onChanged,
              children: [for (var i = 0; i < count; i++) Center(child: Text(label(i), style: textStyle))],
            ),
          ],
        ),
      );
    }

    Widget column(String title, Widget w) => Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(8)),
                  child: Text(title, style: TextStyle(fontSize: 13, color: muted)),
                ),
                const SizedBox(height: 10),
                w,
              ],
            ),
          ),
        );

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(24, 18, 24, 16 + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 40, height: 4, decoration: BoxDecoration(color: fg.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 14),
          Row(
            children: [
              Text('按日期查看', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: fg)),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('不限日期', style: TextStyle(fontSize: 14, color: muted)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              column('年', wheel(_yearCtrl, _maxYear - widget.minYear + 1, (i) => '${widget.minYear + i}', _onYear)),
              column('月', wheel(_monthCtrl, _maxMonth, (i) => '${i + 1}', _onMonth)),
              column('日', wheel(_dayCtrl, _maxDay, (i) => '${i + 1}', _onDay)),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, DateTime(_year, _month, _day)),
              style: FilledButton.styleFrom(foregroundColor: Colors.white, textStyle: const TextStyle(fontSize: 16, color: Colors.white)),
              child: Text('查看 $_year 年 $_month 月 $_day 日'),
            ),
          ),
        ],
      ),
    );
  }
}
