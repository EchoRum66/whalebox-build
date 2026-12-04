import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/secrets.dart';
import '../../../theme/whale_theme.dart';
import '../slash/tavern_dice.dart';
import '../slash/tavern_quick_replies.dart';
import '../slash/tavern_slash.dart';
import '../tavern_models.dart';
import 'deepseek_client.dart';
import 'tavern_dice_sheet.dart';
import 'tavern_engine_ops.dart';
import '../../../feel/feel.dart';
import '../../../tavern_ui/tavern_ui.dart';
import 'tavern_chat_store.dart';
import 'tavern_quick_replies_page.dart';

/// 与角色卡对话。
///
/// 三条硬要求都在这里：
///  * 流式输出，随时能停（停的时候连 HTTP 连接一起关，不是只不读了）；
///  * 失败时草稿留在输入框里，不把用户打的字吞掉；
///  * 世界书命中结果能在调试面板里看到（不然「为什么模型突然提到那个人」没法排查）。
///
/// 输入框上方那一行是「托盘」：输入以 `/` 开头时换成斜杠命令，否则是快捷回复
/// 加掷骰。逻辑在 `../slash/` 下的纯 Dart 文件里，这里只接 UI 和发请求。
/// 「继续写 / 重新生成 / 替我写」这三种动作的请求文本在 `tavern_engine_ops.dart`
/// 里集中定义（对应 dsh-go 的 continueReply / regenerate / impersonate），这里不出现指令串。
class TavernChatPage extends StatefulWidget {
  const TavernChatPage({super.key, required this.card});

  final TavernCard card;

  @override
  State<TavernChatPage> createState() => _TavernChatPageState();
}

class _TavernChatPageState extends State<TavernChatPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  final Secrets _secrets = const Secrets();
  final PromptBuilder _builder = const PromptBuilder();

  final TavernQuickReplies _quick = TavernQuickReplies();
  final TavernDiceChoice _dice = TavernDiceChoice();

  TavernChatStore? _store;
  List<TavernTurn> _turns = const <TavernTurn>[];

  bool _loading = true;
  bool _sending = false;
  String _streamingText = '';
  String? _error;
  ChatCancellation? _cancellation;
  List<String> _lastHits = const <String>[];

  @override
  void initState() {
    super.initState();
    _quick.addListener(_onQuickChanged);
    unawaited(_quick.load());
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _quick.removeListener(_onQuickChanged);
    _quick.dispose();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onQuickChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  Future<void> _load() async {
    try {
      final TavernChatStore store = await TavernChatStore.open();
      final List<TavernTurn> turns = await store.load(widget.card.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _store = store;
        _turns = turns;
        _loading = false;
      });
      _scrollToBottom();
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = '读历史失败：$error';
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) {
        return;
      }
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  /// 发送按钮/回车走这里：先看是不是斜杠命令，不是就按普通一行发。
  ///
  /// 顺序照源码：`/sys`、`/send` 不用模型也不用 Key，最先走；
  /// 其余命令；最后才是普通一行。
  Future<void> _send() async {
    if (_sending) {
      return;
    }
    final ({TavernSlash command, String rest})? slash = tavernSlashOf(_input.text);
    if (slash != null) {
      switch (slash.command) {
        case TavernSlash.narrate:
          await _sendAside(slash.rest, narrate: true);
          return;
        case TavernSlash.sendOnly:
          await _sendAside(slash.rest, narrate: false);
          return;
        case TavernSlash.continueReply:
          await _slashOnLast(continueReply: true);
          return;
        case TavernSlash.regenerate:
          await _slashOnLast(continueReply: false);
          return;
        case TavernSlash.impersonate:
          await _impersonate();
          return;
      }
    }
    final String text = _input.text.trim();
    if (text.isEmpty || _store == null) {
      return;
    }
    await _sendNormal(text);
  }

  /// 普通一行：落盘 -> 请求 -> 落盘回复。
  ///
  /// [clearInput] 为 false 时是快捷回复发出去的，输入框里正在打的字留着。
  Future<void> _sendNormal(String text, {bool clearInput = true}) async {
    final TavernChatStore? store = _store;
    if (store == null) {
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
      _streamingText = '';
      _lastHits = const <String>[];
    });

    // 先把用户这条落盘：即使后面失败，用户说的话也不会丢。
    final TavernTurn userTurn = TavernTurn(
      role: 'user',
      content: text,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await store.append(widget.card.id, userTurn);
    if (!mounted) {
      return;
    }
    setState(() {
      _turns = <TavernTurn>[..._turns, userTurn];
      if (clearInput) {
        _input.clear();
      }
    });
    _scrollToBottom();

    final ({String text, List<String> hits, String? failure}) result = await _stream(
      input: text,
      history: _turns.sublist(0, _turns.length - 1),
    );
    if (!mounted) {
      return;
    }

    if (result.text.isNotEmpty) {
      final TavernTurn assistantTurn = TavernTurn(
        role: 'assistant',
        content: result.text,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        worldBookHits: result.hits,
      );
      await store.append(widget.card.id, assistantTurn);
      if (!mounted) {
        return;
      }
      setState(() {
        _turns = <TavernTurn>[..._turns, assistantTurn];
        _streamingText = '';
        _sending = false;
        _error = result.failure;
      });
      _scrollToBottom();
      return;
    }

    // 一条都没收到：草稿退回输入框，别让用户重打一遍。
    final bool restore = _input.text.trim().isEmpty;
    setState(() {
      _sending = false;
      _streamingText = '';
      _error = result.failure ?? _error ?? '没有收到回复';
    });
    if (restore) {
      _setInputText(text);
    }
  }

  /// `/sys`、`/send`：只把这一行记进故事，不请求回复。
  ///
  /// 失败时把文字放回输入框（源码的 `_sendAside` 就是这样）。
  Future<void> _sendAside(String text, {required bool narrate}) async {
    final TavernChatStore? store = _store;
    if (store == null) {
      return;
    }
    final TavernTurn turn = TavernTurn(
      role: narrate ? 'narration' : 'user',
      content: text,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    _input.clear();
    try {
      await store.append(widget.card.id, turn);
    } on Object {
      if (!mounted) {
        return;
      }
      if (_input.text.trim().isEmpty) {
        _setInputText(text);
      }
      _toast('没能发出去');
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _turns = <TavernTurn>[..._turns, turn];
      _error = null;
    });
    _scrollToBottom();
  }

  /// `/continue`、`/regen`：都作用在最后一条角色回复上。
  ///
  /// 没有那句回复时只提示，什么都不发（源码的 `tavernSlashNoReply`）。
  Future<void> _slashOnLast({required bool continueReply}) async {
    final TavernChatStore? store = _store;
    if (store == null) {
      return;
    }
    if (_turns.isEmpty || _turns.last.role != 'assistant') {
      _toast('还没有可以这样做的回复');
      return;
    }
    _input.clear();

    final List<TavernTurn> older = continueReply
        ? _turns
        : (<TavernTurn>[..._turns]..removeLast());

    setState(() {
      _sending = true;
      _error = null;
      _streamingText = '';
      _lastHits = const <String>[];
      _turns = older;
    });

    final ({String text, List<String> hits, String? failure}) result = await _stream(
      input: continueReply ? TavernEngineOps.continueReply.instruction : TavernEngineOps.regenerate.instruction,
      history: older,
    );
    if (!mounted) {
      return;
    }
    if (result.text.isEmpty) {
      setState(() {
        _sending = false;
        _streamingText = '';
        _error = result.failure ?? _error ?? '没有收到回复';
      });
      return;
    }

    final TavernTurn fresh = TavernTurn(
      role: 'assistant',
      content: result.text,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      worldBookHits: result.hits,
    );
    if (!continueReply) {
      // 历史是「一张卡一个 jsonl、只能追加」，重写只能整个文件重来一遍：
      // 先删，再按原顺序写剩下的，最后写新的这条。
      await store.clear(widget.card.id);
      for (final TavernTurn turn in older) {
        await store.append(widget.card.id, turn);
      }
    }
    await store.append(widget.card.id, fresh);
    if (!mounted) {
      return;
    }
    setState(() {
      _turns = <TavernTurn>[...older, fresh];
      _streamingText = '';
      _sending = false;
      _error = result.failure;
    });
    _scrollToBottom();
  }

  /// `/imp`：模型替你写下一句，流式填进输入框。不发出去，也不落盘。
  Future<void> _impersonate() async {
    if (_sending) {
      return;
    }
    _input.clear();
    setState(() {
      _sending = true;
      _error = null;
      _lastHits = const <String>[];
    });
    final ({String text, List<String> hits, String? failure}) result = await _stream(
      input: TavernEngineOps.impersonate.instruction,
      history: _turns,
      intoComposer: true,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _sending = false;
      _error = result.failure;
    });
    if (result.text.isNotEmpty) {
      _inputFocus.requestFocus();
    }
  }

  /// 拉一次回复。流式写进气泡（或 [intoComposer] 时写进输入框）。
  ///
  /// 失败原因放在返回值里，由调用方决定显示在哪；`_sending` 也由调用方收尾，
  /// 这样「停止」保留已经收到的部分。
  Future<({String text, List<String> hits, String? failure})> _stream({
    required String input,
    required List<TavernTurn> history,
    bool intoComposer = false,
  }) async {
    const List<String> noHits = <String>[];
    final String apiKey = await _secrets.readDeepSeekKey();
    if (apiKey.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _sending = false;
          if (!intoComposer) {
            _streamingText = '';
          }
          _error = '还没填 DeepSeek API Key。到「App 设置 → 模型与密钥」里填一个。';
        });
      }
      return (text: '', hits: noHits, failure: null);
    }

    final String baseUrl = await _secrets.readDeepSeekBaseUrl();
    final String model = await _secrets.readDeepSeekModel();

    final PromptBundle bundle = _builder.build(
      card: widget.card,
      history: history,
      input: input,
    );
    if (mounted) {
      setState(() => _lastHits = bundle.hits);
    }

    final DeepSeekClient client = DeepSeekClient(
      apiKey: apiKey,
      baseUrl: baseUrl,
      model: model,
    );
    final ChatCancellation cancellation = ChatCancellation();
    _cancellation = cancellation;

    final StringBuffer buffer = StringBuffer();
    String? failure;

    await for (final ChatChunk chunk in client.streamChat(
      messages: bundle.messages,
      cancellation: cancellation,
    )) {
      if (!mounted) {
        break;
      }
      if (chunk.error != null) {
        failure = chunk.error;
        break;
      }
      if (chunk.text.isNotEmpty) {
        buffer.write(chunk.text);
        if (intoComposer) {
          // 输入框自己在听，不用整页 setState。
          _setInputText(buffer.toString());
        } else {
          setState(() => _streamingText = buffer.toString());
          _scrollToBottom();
        }
      }
      if (chunk.done) {
        break;
      }
    }

    _cancellation = null;
    return (text: buffer.toString().trim(), hits: bundle.hits, failure: failure);
  }

  void _setInputText(String text) {
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _stop() {
    _cancellation?.cancel();
    setState(() => _sending = false);
  }

  Future<void> _clear() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('清空会话'),
        content: Text('会删掉与「${widget.card.name}」的全部本地历史，不可恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final TavernChatStore? store = _store;
    if (store == null) {
      return;
    }
    await store.clear(widget.card.id);
    if (!mounted) {
      return;
    }
    setState(() => _turns = const <TavernTurn>[]);
  }

  Future<void> _export() async {
    final TavernChatStore? store = _store;
    if (store == null) {
      return;
    }
    if (_turns.isEmpty) {
      _toast('还没有对话内容');
      return;
    }
    final String markdown = await store.exportMarkdown(widget.card, _turns);
    final Directory docs = await getApplicationDocumentsDirectory();
    final String name =
        '${widget.card.name.replaceAll(RegExp(r'[^\w\u4e00-\u9fa5\-]'), '_')}.md';
    final File file = File('${docs.path}/whalebox/tavern/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(markdown);
    if (!mounted) {
      return;
    }
    await SharePlus.instance.share(ShareParams(files: <XFile>[XFile(file.path)]));
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 点命令行上的一条：只填空，不替你发（源码的 `_pickSlash`）。
  void _pickSlash(TavernSlash command) {
    final String text = command.takesText ? '/${command.word} ' : '/${command.word}';
    _setInputText(text);
    _inputFocus.requestFocus();
  }

  /// 快捷回复单击：直接发出去（源码的 `_sendQuick`）。
  Future<void> _sendQuick(String text) async {
    if (_sending) {
      return;
    }
    await _sendNormal(text, clearInput: false);
  }

  /// 快捷回复长按：先放进输入框改（源码的 `_editQuick`）。
  void _editQuick(String text) {
    _setInputText(text);
    _inputFocus.requestFocus();
  }

  /// 全部：行里放不下的那几条，一条一行。
  Future<void> _allQuick() async {
    final ({String text, bool send})? picked = await showModalBottomSheet<({String text, bool send})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext context) {
        final ThemeData theme = Theme.of(context);
        final List<String> replies = _quick.replies;
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Text(
                      '快速回复',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  for (int i = 0; i < replies.length; i++)
                    ListTile(
                      dense: true,
                      title: Text(replies[i].trim()),
                      trailing: IconButton(
                        tooltip: '先改一下',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () =>
                            Navigator.of(context).pop((text: replies[i], send: false)),
                      ),
                      onTap: () => Navigator.of(context).pop((text: replies[i], send: true)),
                    ),
                  ListTile(
                    leading: const Icon(Icons.tune),
                    title: const Text('管理快速回复'),
                    onTap: () {
                      Navigator.of(context).pop();
                      unawaited(_manageQuick());
                    },
                  ),
                  // 源码的托盘还有这几类入口，鲸盒没有对应设施，如实写出来而不是省掉。
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      '未实现：卡脚本按钮（需卡片脚本运行时）、群聊成员与导演建议（需群聊设施）、'
                      '从角色卡导入 SillyTavern 快捷回复（需卡导入管线对接点）。',
                      style: TextStyle(fontSize: 12, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) {
      return;
    }
    if (picked.send) {
      await _sendQuick(picked.text);
    } else {
      _editQuick(picked.text);
    }
  }

  /// 管快速回复：加、改、删、点建议。存在 preferences 里，所有卡共用。
  /// 管理快速回复：打开独立页（照 dsh-go 的 TavernQuickRepliesPage）。
  Future<void> _manageQuick() async {
    await Navigator.of(context).push<void>(
      TavernQuickRepliesPage.route(quick: _quick),
    );
  }

  /// 掷骰：面板里滚，点「放进输入框」才把结果接在输入框后面（源码的 `_dice`）。
  /// 掷骰：面板照 dsh-go 的 TavernDiceSheet（结果打进输入框，不替你发）。
  Future<void> _openDice() async {
    final String? line = await showTavernDiceSheet(context, dice: _dice.value);
    if (line == null || !mounted) {
      return;
    }
    final String before = _input.text.trimRight();
    _setInputText(before.isEmpty ? line : '$before\n$line');
    _inputFocus.requestFocus();
  }

  void _showDebug() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) {
        final ThemeData theme = Theme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '本轮调试',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Text('世界书命中（${_lastHits.length}）', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                if (_lastHits.isEmpty)
                  Text(
                    '本轮没有条目命中。世界书只按关键词注入，不会整本书塞给模型。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                      height: 1.5,
                    ),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _lastHits
                        .map(
                          (String hit) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(hit, style: theme.textTheme.labelSmall),
                          ),
                        )
                        .toList(growable: false),
                  ),
                const SizedBox(height: 16),
                Text(
                  '世界书条目：${widget.card.worldBook?.entries.length ?? 0} 条 · '
                  '历史轮数：${_turns.length}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool ready = !_loading && !_sending;

    return TavernTheme(
      child: Scaffold(
      appBar: AppBar(
        title: Text(widget.card.name),
        actions: <Widget>[
          IconButton(
            tooltip: '本轮调试',
            icon: const Icon(Icons.bug_report_outlined),
            onPressed: _showDebug,
          ),
          IconButton(
            tooltip: '清空会话',
            icon: const Icon(Icons.delete_outline_outlined),
            onPressed: _clear,
          ),
          IconButton(
            tooltip: '导出 Markdown',
            icon: const Icon(Icons.ios_share_outlined),
            onPressed: _export,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: <Widget>[
                Expanded(
                  child: _turns.isEmpty && _streamingText.isEmpty
                      ? _EmptyChat(card: widget.card)
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                          itemCount: _turns.length + (_streamingText.isNotEmpty ? 1 : 0),
                          itemBuilder: (BuildContext context, int index) {
                            if (index >= _turns.length) {
                              return _Bubble(
                                role: 'assistant',
                                text: '$_streamingText▍',
                                name: widget.card.name,
                                streaming: true,
                              );
                            }
                            final TavernTurn turn = _turns[index];
                            return _Bubble(
                              role: turn.role,
                              text: turn.content,
                              name: widget.card.name,
                              hits: turn.worldBookHits,
                            );
                          },
                        ),
                ),
                if (_error != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.error.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                        height: 1.45,
                      ),
                    ),
                  ),
                // 托盘和「帮我写」跟着框里的内容变，只重建这一块。
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _input,
                  builder: (BuildContext context, TextEditingValue value, Widget? _) {
                    // 输入框以 / 开头时换命令行，否则是快捷回复加掷骰。
                    final bool typingSlash = ready && tavernSlashTyping(value.text);
                    return _Composer(
                      controller: _input,
                      focusNode: _inputFocus,
                      sending: _sending,
                      onSend: _send,
                      onStop: _stop,
                      tray: !ready
                          ? null
                          : typingSlash
                              ? _SlashRow(onPick: _pickSlash)
                              : _QuickReplyRow(
                                  replies: _quick.replies,
                                  onSend: _sendQuick,
                                  onEdit: _editQuick,
                                  onDice: () => unawaited(_openDice()),
                                  onManage: () => unawaited(_manageQuick()),
                                  onAll: () => unawaited(_allQuick()),
                                ),
                      // 空着的时候给两个更快的入口：帮我写、接着写。
                      accessory: ready && value.text.isEmpty
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                _ComposerKey(
                                  icon: Icons.edit_outlined,
                                  label: '帮我写',
                                  onPressed: () => unawaited(_impersonate()),
                                ),
                                if (_turns.isNotEmpty && _turns.last.role == 'assistant')
                                  _ComposerKey(
                                    icon: Icons.more_horiz,
                                    label: '接着写',
                                    onPressed: () =>
                                        unawaited(_slashOnLast(continueReply: true)),
                                  ),
                              ],
                            )
                          : null,
                    );
                  },
                ),
              ],
            ),
      ),
    );
  }
}

/// 输入框区域：上面是托盘（命令行或快捷回复），右边是发送。
class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onSend,
    required this.onStop,
    this.tray,
    this.accessory,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final Future<void> Function() onSend;
  final VoidCallback onStop;

  /// 键盘上方那一行；没有就少一行。
  final Widget? tray;

  /// 输入框和发送键之间那一小块；只有框里空着时才有。
  final Widget? accessory;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (tray case final Widget tray?) ...<Widget>[
            SizedBox(height: 36, child: tray),
            const SizedBox(height: 6),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
                  decoration: const InputDecoration(hintText: '说点什么…（/ 开头是命令）'),
                ),
              ),
              if (accessory case final Widget accessory?) ...<Widget>[
                const SizedBox(width: 4),
                accessory,
              ],
              const SizedBox(width: 8),
              SizedBox(
                width: 46,
                height: 46,
                child: sending
                    ? FilledButton(
                        onPressed: onStop,
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: theme.colorScheme.error,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Icon(Icons.stop_outlined, color: Colors.white),
                      )
                    : FilledButton(
                        onPressed: () => onSend(),
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Icon(Icons.arrow_upward_outlined),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 输入框以 `/` 开头时的那一行命令，点一条就把它填进框里。
class _SlashRow extends StatelessWidget {
  const _SlashRow({required this.onPick});

  final void Function(TavernSlash command) onPick;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: TavernSlash.values.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (BuildContext context, int i) {
        final TavernSlash command = TavernSlash.values[i];
        return CapsuleChoiceChip(
          label: command.hint,
          selected: false,
          onSelected: () {
            Feel.tick();
            onPick(command);
          },
        );
      },
    );
  }
}

/// 快捷回复那一行：单击发送，长按放进框里改，最后是全管理和掷骰。
class _QuickReplyRow extends StatelessWidget {
  const _QuickReplyRow({
    required this.replies,
    required this.onSend,
    required this.onEdit,
    required this.onAll,
    required this.onManage,
    required this.onDice,
  });

  final List<String> replies;
  final void Function(String reply) onSend;
  final void Function(String reply) onEdit;
  final VoidCallback onAll;
  final VoidCallback onManage;
  final VoidCallback onDice;

  /// 第一行，短到放得进一颗胶囊（源码 `_QuickReplyRow._label` 同一规则：16 个字截断）。
  static String _label(String reply) {
    final String line = reply.trim().split('\n').first;
    if (line.runes.length <= 16) {
      return line;
    }
    return '${String.fromCharCodes(line.runes.take(16))}…';
  }

  @override
  Widget build(BuildContext context) {
    // 顺序照源码 `_QuickReplyRow`：快捷回复 → 掷骰 →（全部 / 管理）。
    // 源码把「管理」放在设置页的酒馆分组里；鲸盒没有那层设置索引，所以一条回复都没有时
    // 末尾那颗是「管理」（否则进不去加第一条），有回复时末尾是「全部」，管理在「全部」面板底部。
    final bool withAll = replies.isNotEmpty;
    return ListView.separated(
      key: const ValueKey<String>('tavern-quick-replies'),
      scrollDirection: Axis.horizontal,
      itemCount: replies.length + 2,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (BuildContext context, int i) {
        if (i < replies.length) {
          final String reply = replies[i];
          return GestureDetector(
            key: ValueKey<String>('tavern-qr-$i'),
            onLongPress: () => onEdit(reply),
            child: CapsuleChoiceChip(
              label: _label(reply),
              selected: false,
              onSelected: () => onSend(reply),
            ),
          );
        }
        final int tail = i - replies.length;
        if (tail == 0) {
          return CapsuleChoiceChip(
            key: const ValueKey<String>('tavern-dice'),
            icon: Icons.casino_outlined,
            label: '掷骰',
            selected: false,
            onSelected: () {
              Feel.tick();
              onDice();
            },
          );
        }
        if (!withAll) {
          return CapsuleChoiceChip(
            key: const ValueKey<String>('tavern-qr-manage'),
            icon: Icons.tune,
            label: '管理',
            selected: false,
            onSelected: () {
              Feel.tick();
              onManage();
            },
          );
        }
        return CapsuleChoiceChip(
          key: const ValueKey<String>('tavern-qr-all'),
          label: '全部',
          selected: false,
          onSelected: onAll,
        );
      },
    );
  }
}

/// 输入框右边那颗小圆键：帮我写、接着写。
class _ComposerKey extends StatelessWidget {
  const _ComposerKey({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      child: InkResponse(
        onTap: onPressed,
        radius: 20,
        child: SizedBox.square(
          dimension: 40,
          child: Icon(icon, size: 20, color: scheme.onSurface.withValues(alpha: 0.7)),
        ),
      ),
    );
  }
}

/// 掷骰面板：选骰子、滚一次、放进输入框。
class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.role,
    required this.text,
    required this.name,
    this.hits = const <String>[],
    this.streaming = false,
  });

  final String role;
  final String text;
  final String name;
  final List<String> hits;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool isUser = role == 'user';

    // /sys 写进来的旁白：居中，一小块，不当成谁说的话。
    if (role == 'narration') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Center(
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.86,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
              border: Border(left: BorderSide(color: WhalePalette.accent, width: 2)),
            ),
            child: SelectableText(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                height: 1.55,
                fontStyle: FontStyle.italic,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.82,
            ),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: isUser
                  ? theme.colorScheme.primary.withValues(alpha: 0.16)
                  : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(16),
            ),
            child: SelectableText(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            ),
          ),
          if (hits.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text(
                '世界书：${hits.join(' / ')}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: WhalePalette.accent,
                ),
              ),
            ),
          if (streaming)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text(
                '生成中…',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.card});

  final TavernCard card;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String opening = card.firstMessage.trim();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '和 ${card.name} 说第一句话',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          if (opening.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '开场白',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    opening,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            '对话只存在本机（按卡分文件的 jsonl），走你在设置里填的 DeepSeek Key。',
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.5,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
    );
  }
}
