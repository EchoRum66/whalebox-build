import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../tavern_models.dart';
import 'deepseek_client.dart';

/// 一张卡的一条历史消息。
class TavernTurn {
  const TavernTurn({
    required this.role,
    required this.content,
    required this.timestampMs,
    this.worldBookHits = const <String>[],
  });

  final String role;
  final String content;
  final int timestampMs;

  /// 这条 assistant 回复命中了哪些世界书条目（调试用，落盘但不发给模型）。
  final List<String> worldBookHits;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role,
        'content': content,
        'ts': timestampMs,
        if (worldBookHits.isNotEmpty) 'wb': worldBookHits,
      };

  static TavernTurn? tryParse(String line) {
    if (line.trim().isEmpty) return null;
    try {
      final node = jsonDecode(line);
      if (node is! Map) return null;
      final role = node['role']?.toString() ?? '';
      final content = node['content']?.toString() ?? '';
      if (role.isEmpty) return null;
      final wb = node['wb'];
      return TavernTurn(
        role: role,
        content: content,
        timestampMs: (node['ts'] as num?)?.toInt() ?? 0,
        worldBookHits:
            wb is List ? wb.map((e) => e.toString()).toList(growable: false) : const <String>[],
      );
    } catch (_) {
      return null;
    }
  }
}

/// 按卡 id 存历史，一张卡一个 jsonl 文件。
///
/// 为什么是 jsonl 而不是 SQLite：这里的读法永远是「整个会话顺序读一遍」，
/// 没有按字段查询的需求，jsonl 追加写一行就是一次落盘，比开数据库省事
/// 也不丢「写一半」的中间状态（单行损坏就跳过那一行）。
class TavernChatStore {
  TavernChatStore(this._dir);

  final Directory _dir;

  /// 打开默认目录：`<App 文档>/whalebox/tavern/chats/`。
  static Future<TavernChatStore> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/whalebox/tavern/chats');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return TavernChatStore(dir);
  }

  File _fileFor(String cardId) =>
      File('${_dir.path}/${cardId.replaceAll(RegExp(r'[^\w\-]'), '_')}.jsonl');

  /// 读整段历史。坏行跳过，不抛。
  Future<List<TavernTurn>> load(String cardId) async {
    final file = _fileFor(cardId);
    if (!await file.exists()) return const <TavernTurn>[];
    try {
      final lines = await file.readAsLines();
      return lines
          .map(TavernTurn.tryParse)
          .whereType<TavernTurn>()
          .toList(growable: true);
    } catch (_) {
      return const <TavernTurn>[];
    }
  }

  /// 追加一条。
  Future<void> append(String cardId, TavernTurn turn) async {
    final file = _fileFor(cardId);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(
      '${jsonEncode(turn.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  /// 清空一张卡的会话。
  Future<void> clear(String cardId) async {
    final file = _fileFor(cardId);
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// 导出成 Markdown。
  Future<String> exportMarkdown(TavernCard card, List<TavernTurn> turns) async {
    final buffer = StringBuffer()
      ..writeln('# ${card.name}')
      ..writeln();
    if (card.description.isNotEmpty) {
      buffer
        ..writeln('> ${card.description.replaceAll('\n', '\n> ')}')
        ..writeln();
    }
    for (final turn in turns) {
      final who = switch (turn.role) {
        'user' => '我',
        'assistant' => card.name,
        // 斜杠命令 /sys 写进来的旁白。
        'narration' => '旁白',
        _ => turn.role,
      };
      buffer
        ..writeln('## $who')
        ..writeln()
        ..writeln(turn.content)
        ..writeln();
    }
    return buffer.toString();
  }
}

/// 组装好的一次请求。
class PromptBundle {
  const PromptBundle({
    required this.messages,
    required this.hits,
    required this.estimatedChars,
  });

  final List<ChatMessage> messages;

  /// 命中的世界书条目名（给调试面板看）。
  final List<String> hits;

  final int estimatedChars;
}

/// 提示词组装。
///
/// 三条规矩：
///  1. **世界书按关键词命中才注入**，整本塞进去既贵又会让模型混淆；
///  2. 只带最近 [historyWindow] 轮，再往前就超出上下文预算了；
///  3. 人设永远在最前面（system），后面才是对话。
class PromptBuilder {
  const PromptBuilder({
    this.historyWindow = 12,
    this.maxWorldBookEntries = 4,
    this.maxPromptChars = 12000,
  });

  /// 带多少轮历史（一问一答算两轮）。
  final int historyWindow;

  /// 一轮最多注入几条世界书。
  final int maxWorldBookEntries;

  /// 提示词总字数上限，超了就从头砍历史。
  final int maxPromptChars;

  PromptBundle build({
    required TavernCard card,
    required List<TavernTurn> history,
    required String input,
  }) {
    final system = _systemPrompt(card);
    final hits = <String>[];
    final worldBlock = _worldBookBlock(card, history: history, input: input, hits: hits);

    final messages = <ChatMessage>[
      ChatMessage(
        role: 'system',
        content: worldBlock.isEmpty ? system : '$system\n\n$worldBlock',
      ),
    ];

    // 从最近往回取，凑到窗口上限；再整体反转回正序。
    final recent = <ChatMessage>[];
    var used = system.length + input.length;
    for (var i = history.length - 1; i >= 0; i--) {
      final turn = history[i];
      used += turn.content.length;
      if (recent.length >= historyWindow || used > maxPromptChars) break;
      recent.add(ChatMessage(
        role: turn.role == 'assistant' ? 'assistant' : 'user',
        content: turn.content,
      ));
    }
    messages.addAll(recent.reversed);
    messages.add(ChatMessage(role: 'user', content: input));

    return PromptBundle(
      messages: messages,
      hits: hits,
      estimatedChars: used,
    );
  }

  String _systemPrompt(TavernCard card) {
    final parts = <String>['你现在扮演「${card.name}」。'];
    void add(String label, String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      parts.add('$label：$trimmed');
    }

    add('人设', card.personality);
    add('设定', card.description);
    add('场景', card.scenario);
    if (card.systemPrompt.trim().isNotEmpty) {
      parts.add(card.systemPrompt.trim());
    }
    if (card.messageExample.trim().isNotEmpty) {
      parts.add('对话风格示例：\n${card.messageExample.trim()}');
    }
    if (card.postHistoryInstructions.trim().isNotEmpty) {
      parts.add(card.postHistoryInstructions.trim());
    }
    parts.add('保持角色，不要跳出设定解释你自己是 AI。用简体中文回答。');
    return parts.join('\n\n');
  }

  /// 世界书：拿最近几轮 + 当前输入去匹配关键词，命中才注入。
  String _worldBookBlock(
    TavernCard card, {
    required List<TavernTurn> history,
    required String input,
    required List<String> hits,
  }) {
    final book = card.worldBook;
    if (book == null || book.entries.isEmpty) return '';

    // 匹配语料：当前输入优先，其次是最近两轮。
    final recentText = history
        .skip(history.length > 2 ? history.length - 2 : 0)
        .map((t) => t.content)
        .join('\n');
    final corpus = '$input\n$recentText'.toLowerCase();

    final matched = <WorldEntry>[];
    for (final entry in book.entries) {
      if (!entry.enabled) continue;
      final keys = <String>[
        ...entry.keys,
        ...entry.secondaryKeys,
      ].where((k) => k.trim().isNotEmpty).toList(growable: false);
      if (keys.isEmpty) continue;
      final hit = keys.any((key) {
        final needle = entry.caseSensitive ? key : key.toLowerCase();
        final hay = entry.caseSensitive ? corpus : corpus.toLowerCase();
        return hay.contains(needle);
      });
      if (hit) {
        matched.add(entry);
        hits.add(entry.keys.isEmpty ? '(无关键词条目)' : entry.keys.join('/'));
      }
      if (matched.length >= maxWorldBookEntries) break;
    }
    if (matched.isEmpty) return '';

    final buffer = StringBuffer('相关设定（仅供参考，不要直接复述）：');
    for (final entry in matched) {
      buffer.write('\n- ${entry.content.trim()}');
    }
    return buffer.toString();
  }
}
