// 快速回复管理页：加、改、删「输入框上方那一行」里的句子。
//
// 照 dsh-go `ui/tavern/tavern_quick_replies_page.dart` 整块搬入。结构与交互不变：
// 页标题 → 空态（圆形玻璃徽章 + 标题 + 说明 + 「加一条」）→ 有内容时玻璃卡里逐行
// （点整行=改，右侧删除键 `Feel.thud()`）→ 末尾「加一条」行 → 编辑走对话框
// （TextField 自动聚焦、1–4 行、取消/保存）。
//
// 与源码的差异（都是环境差异，不是行为裁剪）：
//  - 数据源从 riverpod `tavernQuickRepliesProvider` 换成鲸盒的
//    `TavernQuickReplies extends ChangeNotifier`（`lib/pages/tavern/slash/`），
//    页面自己挂 listener；
//  - 页面骨架从 dsh-go 的 `AppPage.list`（带滚动渐隐标题栏）换成
//    `Scaffold` + 顶部返回 + 大标题，视觉件仍全走 `lib/tavern_ui/`；
//  - 文案直接从 dsh-go 的 `tavern_zh.arb` 抄中文字面量，没有 l10n 层。

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../tavern_ui/tavern_ui.dart';
import '../slash/tavern_quick_replies.dart';

/// 快捷回复管理页。
///
/// ```dart
/// Navigator.of(context).push(TavernQuickRepliesPage.route(quick: quick));
/// ```
class TavernQuickRepliesPage extends StatefulWidget {
  const TavernQuickRepliesPage({super.key, required this.quick});

  /// 与聊天页共用同一份实例：这里改完，那边立刻看到。
  final TavernQuickReplies quick;

  static Route<void> route({required TavernQuickReplies quick}) =>
      MaterialPageRoute<void>(builder: (_) => TavernQuickRepliesPage(quick: quick));

  @override
  State<TavernQuickRepliesPage> createState() => _TavernQuickRepliesPageState();
}

class _TavernQuickRepliesPageState extends State<TavernQuickRepliesPage> {
  TavernQuickReplies get _quick => widget.quick;

  Future<void> _add() async {
    final text = await _editReply(context, '');
    if (text != null) await _quick.add(text);
  }

  Future<void> _edit(int index, String initial) async {
    final text = await _editReply(context, initial);
    if (text != null) await _quick.replaceAt(index, text);
  }

  @override
  Widget build(BuildContext context) {
    return TavernTheme(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            body: SafeArea(
              bottom: false,
              child: AnimatedBuilder(
                animation: _quick,
                builder: (context, _) {
                  final replies = _quick.replies;
                  return ListView(
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      _PageHeader(title: '快速回复'),
                      if (replies.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: EmptyView(
                            icon: AppIcons.reply,
                            title: '还没有快速回复',
                            message: '显示在输入框上方：单击直接发送，长按先填入输入框修改。',
                            actionLabel: '加一条',
                            onAction: () => unawaited(_add()),
                          ),
                        )
                      else
                        SettingsSection(
                          footer: const Text('显示在输入框上方：单击直接发送，长按先填入输入框修改。'),
                          children: [
                            for (final (i, reply) in replies.indexed)
                              SettingsTile(
                                key: ValueKey('tavern-qr-row-$i'),
                                title: reply,
                                trailing: IconButton(
                                  key: ValueKey('tavern-qr-delete-$i'),
                                  tooltip: '删除',
                                  icon: Icon(
                                    AppIcons.delete,
                                    size: 18,
                                    color: DshColors.of(context).textTertiary,
                                  ),
                                  onPressed: () {
                                    Feel.thud();
                                    unawaited(_quick.removeAt(i));
                                  },
                                ),
                                onTap: () => unawaited(_edit(i, reply)),
                              ),
                            SettingsTile(
                              key: const ValueKey('tavern-qr-add'),
                              icon: AppIcons.add,
                              tinted: false,
                              title: '加一条',
                              chevron: false,
                              onTap: () => unawaited(_add()),
                            ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 顶部：一行返回圆键 + 页面大标题。
class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 44,
            child: IconButton(
              tooltip: '返回',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: Icon(AppIcons.back, size: 22, color: theme.colorScheme.onSurface),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 0, 0),
            child: Text(title, style: AppType.display(size: 30)),
          ),
        ],
      ),
    );
  }
}

/// 写下来的一行，或取消/留空时的 null。
Future<String?> _editReply(BuildContext context, String initial) async {
  final text = await showDialog<String>(
    context: context,
    builder: (_) => TavernTheme(child: _ReplyDialog(initial: initial)),
  );
  return text == null || text.trim().isEmpty ? null : text;
}

/// 自己持有输入框，随路由一起释放。
class _ReplyDialog extends StatefulWidget {
  const _ReplyDialog({required this.initial});

  final String initial;

  @override
  State<_ReplyDialog> createState() => _ReplyDialogState();
}

class _ReplyDialogState extends State<_ReplyDialog> {
  late final TextEditingController _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial.isEmpty ? '加一条' : '修改'),
      content: TextField(
        key: const ValueKey('tavern-qr-field'),
        controller: _field,
        autofocus: true,
        minLines: 1,
        maxLines: 4,
        decoration: const InputDecoration(hintText: '比如：*环顾四周，看有没有别人*'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        TextButton(
          key: const ValueKey('tavern-qr-save'),
          onPressed: () => Navigator.of(context).pop(_field.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
