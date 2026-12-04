/// 斜杠命令：输入框里以 `/` 开头的几个词。
///
/// 从 dsh-go 的 `app/lib/tavern/tavern_slash.dart` 搬过来，只去掉那套
/// riverpod / l10n 外壳：命令表、别名、解析规则一字不改，中文名照抄
/// `tavern_zh.arb`（tavernNarrate / tavernSendOnly / … 那一组）。
/// 执行交给对话页，所以这里是纯 Dart，不依赖任何状态容器。
library;

enum TavernSlash {
  /// `/sys`、`/nar`、`/narrate`：以旁白身份发，不请求回复。
  narrate('sys', true, '以旁白身份发'),

  /// `/send`：只发，不回复。
  sendOnly('send', true, '只发，不回复'),

  /// `/continue`、`/cont`：最后一条回复接着往下写。
  continueReply('continue', false, '接着写'),

  /// `/regen`、`/regenerate`：最后一条回复重新生成。
  regenerate('regen', false, '重新生成'),

  /// `/imp`、`/impersonate`：模型替你写下一句，填进输入框。
  impersonate('imp', false, '帮我写');

  const TavernSlash(this.word, this.takesText, this.label);

  /// 打出来最短的那个写法（提示里显示的就是它）。
  final String word;

  /// 后面要不要跟内容。
  final bool takesText;

  /// 中文名，和源码的 l10n 一致。
  final String label;

  /// 全部写法，第一个等于 [word]。
  List<String> get aliases => switch (this) {
        TavernSlash.narrate => const <String>['sys', 'nar', 'narrate'],
        TavernSlash.sendOnly => const <String>['send'],
        TavernSlash.continueReply => const <String>['continue', 'cont'],
        TavernSlash.regenerate => const <String>['regen', 'regenerate'],
        TavernSlash.impersonate => const <String>['imp', 'impersonate'],
      };

  /// 命令行上那颗胶囊的字：`/sys 以旁白身份发`。
  String get hint => '/$word $label';
}

/// 写法到命令的反查表。
final Map<String, TavernSlash> _byWord = <String, TavernSlash>{
  for (final TavernSlash command in TavernSlash.values)
    for (final String alias in command.aliases) alias: command,
};

/// 把 [text] 当斜杠命令解析，返回命令和它后面的内容。
///
/// 不是命令时返回 null：没有 `/`、词不认识、缺内容，或者不该带内容却带了。
/// 这几种情况都按普通一行发给模型，和源码一致。
({TavernSlash command, String rest})? tavernSlashOf(String text) {
  final Match? match =
      RegExp(r'^/([A-Za-z]+)(?:[ \t\n]+([\s\S]*))?$').firstMatch(text.trim());
  if (match == null) {
    return null;
  }
  final TavernSlash? command = _byWord[match[1]!.toLowerCase()];
  if (command == null) {
    return null;
  }
  final String rest = (match[2] ?? '').trim();
  if (command.takesText && rest.isEmpty) {
    return null;
  }
  if (!command.takesText && rest.isNotEmpty) {
    return null;
  }
  return (command: command, rest: rest);
}

/// 输入框是不是停在命令那一行：源码用 `_input.text.trimLeft().startsWith('/')`
/// 决定键盘上方显示命令行还是快速回复行。
bool tavernSlashTyping(String text) => text.trimLeft().startsWith('/');
