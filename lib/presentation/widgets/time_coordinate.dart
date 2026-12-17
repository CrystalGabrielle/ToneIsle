import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 手动输入锚点时使用的固定格式。符号由界面画出，用户只填数字。
enum TimecodeInputFormat {
  /// `分:秒.毫秒`，分可到 99。
  clock,

  /// `时:分:秒.毫秒`，分和秒限制在 0–59。
  hours,

  /// 纯毫秒整数。
  millis,
}

/// 时间坐标的显示与手动输入（PRD §17.6）。
///
/// 单轨与多轨共用：所有可拖动的时间对象（选区起止、试听条）都能通过
/// 输入 `mm:ss.mmm` 或纯毫秒精确定位，作为手势之外的第二条操作路径。
class TimeCoordinateField extends StatelessWidget {
  const TimeCoordinateField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.color,
    this.icon,
  });

  final String label;
  final String value;
  final Future<void> Function() onTap;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      label: '$label $value，点击输入时间坐标',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => unawaited(onTap()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(icon, size: 13, color: color),
                    ),
                  Text(
                    label,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: color ?? theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 弹出固定格式的数字时间输入，返回毫秒。取消返回 null。
Future<int?> askTimeCoordinate(
  BuildContext context, {
  required String title,
  required int currentMs,
  int? maxMs,
}) async {
  final int? ms = await showDialog<int>(
    context: context,
    builder: (BuildContext ctx) => _DigitTimeDialog(
      title: title,
      initialMs: currentMs,
    ),
  );
  if (ms == null) return null;
  return ms.clamp(0, maxMs ?? (1 << 31)).toInt();
}

/// 对话框自己持有并释放 TextEditingController，避免退出动画期间
/// "used after being disposed" 红屏（真机 14:57:47 问题的修复方式）。
///
/// 冒号和小数点是固定分隔，不能键入；顶部开关在三种格式间切换。
class _DigitTimeDialog extends StatefulWidget {
  const _DigitTimeDialog({required this.title, required this.initialMs});

  final String title;
  final int initialMs;

  @override
  State<_DigitTimeDialog> createState() => _DigitTimeDialogState();
}

class _DigitTimeDialogState extends State<_DigitTimeDialog> {
  late TimecodeInputFormat _format;
  final TextEditingController _hours = TextEditingController();
  final TextEditingController _minutes = TextEditingController();
  final TextEditingController _seconds = TextEditingController();
  final TextEditingController _millis = TextEditingController();
  final TextEditingController _totalMillis = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _format = widget.initialMs >= 3600000
        ? TimecodeInputFormat.hours
        : TimecodeInputFormat.clock;
    _write(widget.initialMs);
  }

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    _seconds.dispose();
    _millis.dispose();
    _totalMillis.dispose();
    super.dispose();
  }

  void _write(int ms) {
    final int safe = ms < 0 ? 0 : ms;
    _hours.text = (safe ~/ 3600000).toString().padLeft(2, '0');
    _minutes.text = _format == TimecodeInputFormat.clock
        ? (safe ~/ 60000).toString().padLeft(2, '0')
        : ((safe % 3600000) ~/ 60000).toString().padLeft(2, '0');
    _seconds.text = ((safe % 60000) ~/ 1000).toString().padLeft(2, '0');
    _millis.text = (safe % 1000).toString().padLeft(3, '0');
    _totalMillis.text = safe.toString();
  }

  int? _read() {
    int n(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;
    switch (_format) {
      case TimecodeInputFormat.millis:
        if (_totalMillis.text.trim().isEmpty) {
          _error = '请输入毫秒数字';
          return null;
        }
        return n(_totalMillis);
      case TimecodeInputFormat.clock:
        final int minutes = n(_minutes);
        final int seconds = n(_seconds);
        final int millis = n(_millis);
        if (seconds > 59) {
          _error = '秒只能填 0–59';
          return null;
        }
        if (millis > 999) {
          _error = '毫秒只能填 0–999';
          return null;
        }
        return minutes * 60000 + seconds * 1000 + millis;
      case TimecodeInputFormat.hours:
        final int minutes = n(_minutes);
        final int seconds = n(_seconds);
        final int millis = n(_millis);
        if (minutes > 59) {
          _error = '分只能填 0–59';
          return null;
        }
        if (seconds > 59) {
          _error = '秒只能填 0–59';
          return null;
        }
        if (millis > 999) {
          _error = '毫秒只能填 0–999';
          return null;
        }
        return n(_hours) * 3600000 + minutes * 60000 + seconds * 1000 + millis;
    }
  }

  void _switchFormat(TimecodeInputFormat next) {
    if (next == _format) return;
    final int current = _composeClamped();
    setState(() {
      _error = null;
      _format = next;
      _write(current);
    });
  }

  /// 切换格式时把越界数字收进合法范围，避免分秒栏对不上。
  int _composeClamped() {
    int n(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;
    switch (_format) {
      case TimecodeInputFormat.millis:
        return n(_totalMillis);
      case TimecodeInputFormat.clock:
        return n(_minutes) * 60000 +
            n(_seconds).clamp(0, 59) * 1000 +
            n(_millis).clamp(0, 999);
      case TimecodeInputFormat.hours:
        return n(_hours) * 3600000 +
            n(_minutes).clamp(0, 59) * 60000 +
            n(_seconds).clamp(0, 59) * 1000 +
            n(_millis).clamp(0, 999);
    }
  }

  void _submit() {
    final int? ms = _read();
    if (ms == null) {
      setState(() {});
      return;
    }
    Navigator.of(context).pop(ms);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SegmentedButton<TimecodeInputFormat>(
            showSelectedIcon: false,
            segments: const <ButtonSegment<TimecodeInputFormat>>[
              ButtonSegment<TimecodeInputFormat>(
                value: TimecodeInputFormat.clock,
                label: Text('分:秒'),
              ),
              ButtonSegment<TimecodeInputFormat>(
                value: TimecodeInputFormat.hours,
                label: Text('时:分:秒'),
              ),
              ButtonSegment<TimecodeInputFormat>(
                value: TimecodeInputFormat.millis,
                label: Text('纯毫秒'),
              ),
            ],
            selected: <TimecodeInputFormat>{_format},
            onSelectionChanged: (Set<TimecodeInputFormat> value) {
              _switchFormat(value.first);
            },
          ),
          const SizedBox(height: 14),
          if (_format == TimecodeInputFormat.millis)
            _DigitBox(
              controller: _totalMillis,
              label: '毫秒',
              maxDigits: 8,
              autofocus: true,
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (_format == TimecodeInputFormat.hours) ...<Widget>[
                  _DigitBox(controller: _hours, label: '时', maxDigits: 2, autofocus: true),
                  const _Sep(':'),
                ],
                _DigitBox(
                  controller: _minutes,
                  label: '分',
                  maxDigits: 2,
                  autofocus: _format == TimecodeInputFormat.clock,
                ),
                const _Sep(':'),
                _DigitBox(controller: _seconds, label: '秒', maxDigits: 2),
                const _Sep('.'),
                _DigitBox(controller: _millis, label: '毫秒', maxDigits: 3),
              ],
            ),
          const SizedBox(height: 8),
          Text(
            _error ?? '只输入数字，冒号和小数点已固定',
            style: theme.textTheme.bodySmall?.copyWith(
              color: _error == null
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.error,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 14, 2, 0),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _DigitBox extends StatelessWidget {
  const _DigitBox({
    required this.controller,
    required this.label,
    required this.maxDigits,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final int maxDigits;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: TextField(
        controller: controller,
        autofocus: autofocus,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(maxDigits),
        ],
        decoration: InputDecoration(
          isDense: true,
          labelText: label,
          counterText: '',
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
