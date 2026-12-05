/// 引导里勾「手机操控」「读写手机里的文件」时要过的三道门（照 dsh-go
/// `ui/phone/phone_disclosure_sheet.dart` 与 `ui/access/phone_mode_sheet.dart`）。
///
/// 为什么不能只做一个开关：手机操控能看屏幕、能替人点按，属于必须显著披露的
/// 能力；文件访问会碰到相册和文档。dsh-go 的做法是——勾手机操控先给一份
/// 五条披露，同意之后再问「确认方式」；勾文件先给一次风险提示。拒绝则勾选框
/// 保持空。这里照做，文案取 dsh-go 的中文原文。
library;

import 'package:flutter/material.dart';

import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart';

/// 披露被怎么关掉的。
enum PhoneDisclosureAnswer { agree, notNow }

/// 手机操控的显著披露。同意返回 true。
Future<bool> showPhoneDisclosure(BuildContext context) async {
  final answer = await showModalBottomSheet<PhoneDisclosureAnswer>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => const _PhoneDisclosureSheet(),
  );
  return answer == PhoneDisclosureAnswer.agree;
}

class _PhoneDisclosureSheet extends StatelessWidget {
  const _PhoneDisclosureSheet();

  static const List<(IconData, String, String)> _items = <(IconData, String, String)>[
    (
      Icons.text_fields_outlined,
      '读什么',
      '当前屏幕上的文字。用能看图的模型时，可能附一张截图。',
    ),
    (
      Icons.schedule_outlined,
      '什么时候读',
      '只在你发起任务，或点「读一下当前屏幕」时。平时不读。',
    ),
    (
      Icons.cloud_outlined,
      '发给谁',
      '发给你选的 DeepSeek 模型（云端）。银行卡号、身份证号会先打码。',
    ),
    (
      Icons.block_outlined,
      '默认不做',
      '不输密码和验证码，不改系统设置，遇到就交还给你。银行、支付类 App 也不碰。',
    ),
    (
      Icons.pan_tool_outlined,
      '你随时能停',
      '操作时屏幕上有悬浮条，可以暂停、停止或插话。手机要亮屏、解锁。',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('开启手机操控前', style: theme.textTheme.titleLarge?.copyWith(fontSize: 20)),
            const SizedBox(height: 6),
            Text(
              '鲸盒会像你一样看屏幕、点按，帮你把事办完。开启前，先了解这几点：',
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.6,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            WhaleCard(
              children: <Widget>[
                for (final (icon, title, text) in _items)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SizedBox(
                          width: 32,
                          height: 22,
                          child: Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(title, style: theme.textTheme.titleSmall?.copyWith(fontSize: 15, height: 1.45)),
                              const SizedBox(height: 2),
                              Text(
                                text,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '开启后引擎会重启一次，进行中的回复会中断',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => Navigator.pop(context, PhoneDisclosureAnswer.notNow),
                    child: const Text('先不开'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => Navigator.pop(context, PhoneDisclosureAnswer.agree),
                    child: const Text('同意并开启'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 确认方式：`each`（关键步骤先问我）/ `always`（全程自动）。关掉返回 null。
Future<String?> showPhoneModeSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => const _PhoneModeSheet(),
  );
}

class _PhoneModeSheet extends StatefulWidget {
  const _PhoneModeSheet();

  @override
  State<_PhoneModeSheet> createState() => _PhoneModeSheetState();
}

class _PhoneModeSheetState extends State<_PhoneModeSheet> {
  String? _picked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final auto = _picked == 'always';
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('选择确认方式', style: theme.textTheme.titleLarge?.copyWith(fontSize: 20)),
            const SizedBox(height: 6),
            Text(
              '随时可在设置里更改',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            WhaleCard(
              children: <Widget>[
                for (final (value, icon, title, hint) in <(String, IconData, String, String)>[
                  ('each', Icons.pan_tool_outlined, '关键步骤先问我', '进新 App、发送、删除、付款前先问'),
                  ('always', Icons.bolt_outlined, '全程自动', '不再询问，全程免打扰'),
                ])
                  WhaleRow(
                    icon: icon,
                    title: title,
                    subtitle: hint,
                    showArrow: false,
                    onTap: () => setState(() => _picked = value),
                    trailingText: _picked == value ? '已选' : null,
                  ),
              ],
            ),
            if (auto) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '这些仍由你来操作\n'
                  '系统设置和权限页面、密码和验证码、鲸盒自身仍由你来操作；'
                  '银行、支付类 App 默认不碰，可在设置里调整。',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.6, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
            const SizedBox(height: 18),
            WhalePrimaryButton(
              label: auto ? '开启全程自动' : '继续',
              enabled: _picked != null,
              onPressed: () => Navigator.pop(context, _picked),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「读写手机里的文件」的风险提示。同意返回 true。
Future<bool> confirmFilesRisk(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) {
      final theme = Theme.of(dialog);
      return AlertDialog(
        title: const Text('让 AI 读写手机里的文件？'),
        content: Text(
          '打开后，模型在处理任务时能读取你选的文件，也能保存它生成的内容。'
          '照片、下载、文档都在范围内；它不会自己去翻你没收起来的文件，'
          '但你在对话里提到的路径它能打开。',
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('先不开')),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('允许')),
        ],
      );
    },
  );
  return ok == true;
}

/// 引导里用到的那几个图标（鲸盒没有自己的图标字体，直接用 Material）。
IconData accessItemIcon(String name) => switch (name) {
      'mic' => Icons.mic_none_outlined,
      'storage' => Icons.folder_open_outlined,
      'notifications' => Icons.notifications_none_outlined,
      'battery' => Icons.battery_charging_full_outlined,
      'vendorBackground' => Icons.battery_alert_outlined,
      'autostart' => Icons.restart_alt_outlined,
      'accessibility' => Icons.accessibility_new_outlined,
      'popup' => Icons.open_in_new_outlined,
      'overlay' => Icons.layers_outlined,
      _ => Icons.tune_outlined,
    };

/// 一处小工具：把 AccessState 翻成界面上的字（照 dsh-go 的 accessStateOn 等）。
String accessStateLabel(String state) => switch (state) {
      'on' => '已开启',
      'off' => '未开启',
      'visited' => '已去设置',
      _ => '去设置',
    };

/// 与 [WhalePalette] 对齐的状态色。
Color accessStateColor(String state, ColorScheme scheme) => switch (state) {
      'on' => const Color(0xFF3C9A82),
      'visited' => WhalePalette.accent,
      _ => scheme.onSurface.withValues(alpha: 0.55),
    };
