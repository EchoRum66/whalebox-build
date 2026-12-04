import 'dart:convert';

/// 酒馆模块的数据模型。
///
/// 全部解析走「宽容读取」：字段缺失、类型错、null、数组里混入非字符串，
/// 都只会退化成默认值，绝不抛异常。这样从外部导入的脏卡不会炸掉界面。

const Object _unset = Object();

/// 宽容转字符串。
String asLooseString(Object? value, {String fallback = ''}) {
  if (value == null) {
    return fallback;
  }
  if (value is String) {
    return value;
  }
  if (value is num || value is bool) {
    return value.toString();
  }
  if (value is List) {
    final parts = <String>[];
    for (final item in value) {
      final text = asLooseString(item);
      if (text.isNotEmpty) {
        parts.add(text);
      }
    }
    return parts.join('\n');
  }
  if (value is Map) {
    try {
      return jsonEncode(value);
    } on Object {
      return fallback;
    }
  }
  return fallback;
}

/// 宽容转字符串列表：兼容单字符串、null、混杂数组。
List<String> asLooseStringList(Object? value) {
  if (value == null) {
    return const <String>[];
  }
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? const <String>[] : <String>[trimmed];
  }
  if (value is List) {
    final out = <String>[];
    for (final item in value) {
      final text = asLooseString(item).trim();
      if (text.isNotEmpty) {
        out.add(text);
      }
    }
    return out;
  }
  if (value is Map) {
    return const <String>[];
  }
  final single = asLooseString(value).trim();
  return single.isEmpty ? const <String>[] : <String>[single];
}

/// 宽容转 bool：兼容 "true"/"1"/1/0。
bool asLooseBool(Object? value, {bool fallback = false}) {
  if (value == null) {
    return fallback;
  }
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    final text = value.trim().toLowerCase();
    if (text == 'true' || text == '1' || text == 'yes' || text == 'on') {
      return true;
    }
    if (text == 'false' || text == '0' || text == 'no' || text == 'off') {
      return false;
    }
  }
  return fallback;
}

/// 宽容转 double：兼容 "12.5"。
double asLooseDouble(Object? value, {double fallback = 0}) {
  if (value == null) {
    return fallback;
  }
  if (value is double) {
    return value;
  }
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    if (parsed != null) {
      return parsed;
    }
  }
  return fallback;
}

/// 宽容转 int：兼容 "12"、12.0。
int asLooseInt(Object? value, {int fallback = 0}) {
  if (value == null) {
    return fallback;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    final parsed = int.tryParse(value.trim()) ??
        double.tryParse(value.trim())?.toInt();
    if (parsed != null) {
      return parsed;
    }
  }
  return fallback;
}

/// 按候选键的顺序取第一个非空文本。
String _pickText(Map<dynamic, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final text = asLooseString(json[key]);
    if (text.isNotEmpty) {
      return text;
    }
  }
  return '';
}

bool _listEquals(List<String> a, List<String> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// 世界书条目（SillyTavern character_book.entries）。
class WorldEntry {
  const WorldEntry({
    this.keys = const <String>[],
    this.secondaryKeys = const <String>[],
    this.content = '',
    this.enabled = true,
    this.insertionOrder = 100,
    this.caseSensitive = false,
    this.constant = false,
    this.selective = false,
  });

  final List<String> keys;
  final List<String> secondaryKeys;
  final String content;
  final bool enabled;
  final double insertionOrder;
  final bool caseSensitive;
  final bool constant;
  final bool selective;

  String get label {
    if (keys.isNotEmpty) {
      return keys.join('、');
    }
    if (content.isNotEmpty) {
      final head = content.replaceAll('\n', ' ');
      return head.length > 18 ? '${head.substring(0, 18)}…' : head;
    }
    return '未命名条目';
  }

  factory WorldEntry.fromJson(Map<dynamic, dynamic> json) {
    return WorldEntry(
      keys: asLooseStringList(json['keys'] ?? json['key']),
      secondaryKeys: asLooseStringList(
        json['secondary_keys'] ?? json['secondaryKeys'],
      ),
      content: asLooseString(json['content']),
      enabled: asLooseBool(json['enabled'], fallback: true),
      insertionOrder: asLooseDouble(
        json['insertion_order'] ?? json['insertionOrder'],
        fallback: 100,
      ),
      caseSensitive: asLooseBool(
        json['case_sensitive'] ?? json['caseSensitive'],
      ),
      constant: asLooseBool(json['constant']),
      selective: asLooseBool(json['selective']),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'keys': <String>[...keys],
      'secondary_keys': <String>[...secondaryKeys],
      'content': content,
      'enabled': enabled,
      'insertion_order': insertionOrder,
      'case_sensitive': caseSensitive,
      'constant': constant,
      'selective': selective,
    };
  }

  WorldEntry copyWith({
    List<String>? keys,
    List<String>? secondaryKeys,
    String? content,
    bool? enabled,
    double? insertionOrder,
    bool? caseSensitive,
    bool? constant,
    bool? selective,
  }) {
    return WorldEntry(
      keys: keys ?? this.keys,
      secondaryKeys: secondaryKeys ?? this.secondaryKeys,
      content: content ?? this.content,
      enabled: enabled ?? this.enabled,
      insertionOrder: insertionOrder ?? this.insertionOrder,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      constant: constant ?? this.constant,
      selective: selective ?? this.selective,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is WorldEntry &&
        _listEquals(keys, other.keys) &&
        _listEquals(secondaryKeys, other.secondaryKeys) &&
        content == other.content &&
        enabled == other.enabled &&
        insertionOrder == other.insertionOrder &&
        caseSensitive == other.caseSensitive &&
        constant == other.constant &&
        selective == other.selective;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(keys),
        Object.hashAll(secondaryKeys),
        content,
        enabled,
        insertionOrder,
        caseSensitive,
        constant,
        selective,
      );
}

/// 世界书（角色书）。
class WorldBook {
  const WorldBook({this.name = '', this.entries = const <WorldEntry>[]});

  final String name;
  final List<WorldEntry> entries;

  factory WorldBook.fromJson(Map<dynamic, dynamic> json) {
    final rawEntries = json['entries'] ?? json['entry'];
    final entries = <WorldEntry>[];
    if (rawEntries is List) {
      for (final item in rawEntries) {
        if (item is Map) {
          entries.add(WorldEntry.fromJson(item));
        }
      }
    } else if (rawEntries is Map) {
      // 兼容 {entries: {"0": {...}}} 这种以 id 为键的形态。
      for (final value in rawEntries.values) {
        if (value is Map) {
          entries.add(WorldEntry.fromJson(value));
        }
      }
    }
    return WorldBook(
      name: asLooseString(json['name']),
      entries: entries,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'name': name,
      'entries': entries.map((entry) => entry.toJson()).toList(),
      'extensions': const <String, dynamic>{},
    };
  }

  WorldBook copyWith({String? name, List<WorldEntry>? entries}) {
    return WorldBook(
      name: name ?? this.name,
      entries: entries ?? this.entries,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! WorldBook || name != other.name) {
      return false;
    }
    if (entries.length != other.entries.length) {
      return false;
    }
    for (var i = 0; i < entries.length; i++) {
      if (entries[i] != other.entries[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(name, Object.hashAll(entries));
}

/// 角色卡，字段名对齐 SillyTavern v2/v3 规范。
class TavernCard {
  const TavernCard({
    this.id = '',
    this.name = '',
    this.description = '',
    this.personality = '',
    this.scenario = '',
    this.firstMessage = '',
    this.messageExample = '',
    this.creatorNotes = '',
    this.systemPrompt = '',
    this.postHistoryInstructions = '',
    this.alternateGreetings = const <String>[],
    this.tags = const <String>[],
    this.creator = '',
    this.characterVersion = '',
    this.worldBook,
    this.avatarPath,
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  /// 本地主键，仅 WhaleBox 使用（写进 JSON 的 whalebox_id）。
  final String id;
  final String name;
  final String description;
  final String personality;
  final String scenario;
  final String firstMessage;
  final String messageExample;
  final String creatorNotes;
  final String systemPrompt;
  final String postHistoryInstructions;
  final List<String> alternateGreetings;
  final List<String> tags;
  final String creator;
  final String characterVersion;
  final WorldBook? worldBook;
  final String? avatarPath;
  final int createdAt;
  final int updatedAt;

  /// 展示用名字，空卡兜底。
  String get displayName {
    final trimmed = name.trim();
    return trimmed.isEmpty ? '未命名角色' : trimmed;
  }

  /// 摘要：描述为空时退回性格/场景。
  String get summary {
    for (final text in <String>[description, personality, scenario]) {
      final trimmed = text.trim();
      if (trimmed.isNotEmpty) {
        return trimmed;
      }
    }
    return '还没有填写简介';
  }

  /// 从「平铺 v2 卡」或「{spec, spec_version, data:{...}} 包装卡」解析。
  factory TavernCard.fromAnyJson(Map<dynamic, dynamic> json) {
    var data = json;
    final rawData = json['data'];
    if (rawData is Map) {
      final spec = asLooseString(json['spec']);
      if (spec.isNotEmpty || rawData.containsKey('name')) {
        data = rawData;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final bookJson =
        data['character_book'] ?? data['characterBook'] ?? data['world_book'];
    WorldBook? worldBook;
    if (bookJson is Map) {
      worldBook = WorldBook.fromJson(bookJson);
    }
    return TavernCard(
      id: _pickText(data, <String>['whalebox_id', 'id']),
      name: _pickText(data, <String>['name', 'char_name']),
      description: _pickText(data, <String>['description', 'char_persona']),
      personality: _pickText(data, <String>['personality']),
      scenario: _pickText(data, <String>['scenario', 'world_scenario']),
      firstMessage: _pickText(
        data,
        <String>['first_mes', 'firstMessage', 'char_greeting'],
      ),
      messageExample: _pickText(
        data,
        <String>['mes_example', 'messageExample', 'example_dialogue'],
      ),
      creatorNotes: _pickText(data, <String>['creator_notes', 'creatorNotes']),
      systemPrompt: _pickText(data, <String>['system_prompt', 'systemPrompt']),
      postHistoryInstructions: _pickText(
        data,
        <String>['post_history_instructions', 'postHistoryInstructions'],
      ),
      alternateGreetings: asLooseStringList(
        data['alternate_greetings'] ?? data['alternateGreetings'],
      ),
      tags: asLooseStringList(data['tags']),
      creator: _pickText(data, <String>['creator', 'author']),
      characterVersion: _pickText(
        data,
        <String>['character_version', 'characterVersion'],
      ),
      worldBook: worldBook,
      createdAt: asLooseInt(data['created_at'], fallback: now),
      updatedAt: asLooseInt(data['updated_at'], fallback: now),
    );
  }

  /// 平铺 v2 形态（SillyTavern 的 chara 关键字内容）。
  Map<String, dynamic> toFlatJson() {
    return <String, dynamic>{
      'name': name,
      'description': description,
      'personality': personality,
      'scenario': scenario,
      'first_mes': firstMessage,
      'mes_example': messageExample,
      'creator_notes': creatorNotes,
      'system_prompt': systemPrompt,
      'post_history_instructions': postHistoryInstructions,
      'alternate_greetings': <String>[...alternateGreetings],
      'tags': <String>[...tags],
      'creator': creator,
      'character_version': characterVersion,
      if (worldBook != null) 'character_book': worldBook!.toJson(),
      'extensions': const <String, dynamic>{},
      'spec': 'chara_card_v2',
      'spec_version': '2.0',
      'whalebox_id': id,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  /// v3 包装形态：{spec, spec_version, data:{...}}。
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'spec': 'chara_card_v3',
      'spec_version': '3.0',
      'data': toFlatJson(),
    };
  }

  TavernCard copyWith({
    String? id,
    String? name,
    String? description,
    String? personality,
    String? scenario,
    String? firstMessage,
    String? messageExample,
    String? creatorNotes,
    String? systemPrompt,
    String? postHistoryInstructions,
    List<String>? alternateGreetings,
    List<String>? tags,
    String? creator,
    String? characterVersion,
    Object? worldBook = _unset,
    Object? avatarPath = _unset,
    int? createdAt,
    int? updatedAt,
  }) {
    return TavernCard(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      personality: personality ?? this.personality,
      scenario: scenario ?? this.scenario,
      firstMessage: firstMessage ?? this.firstMessage,
      messageExample: messageExample ?? this.messageExample,
      creatorNotes: creatorNotes ?? this.creatorNotes,
      systemPrompt: systemPrompt ?? this.systemPrompt,
      postHistoryInstructions:
          postHistoryInstructions ?? this.postHistoryInstructions,
      alternateGreetings: alternateGreetings ?? this.alternateGreetings,
      tags: tags ?? this.tags,
      creator: creator ?? this.creator,
      characterVersion: characterVersion ?? this.characterVersion,
      worldBook:
          identical(worldBook, _unset) ? this.worldBook : worldBook as WorldBook?,
      avatarPath: identical(avatarPath, _unset)
          ? this.avatarPath
          : avatarPath as String?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is TavernCard &&
        id == other.id &&
        name == other.name &&
        description == other.description &&
        personality == other.personality &&
        scenario == other.scenario &&
        firstMessage == other.firstMessage &&
        messageExample == other.messageExample &&
        creatorNotes == other.creatorNotes &&
        systemPrompt == other.systemPrompt &&
        postHistoryInstructions == other.postHistoryInstructions &&
        _listEquals(alternateGreetings, other.alternateGreetings) &&
        _listEquals(tags, other.tags) &&
        creator == other.creator &&
        characterVersion == other.characterVersion &&
        worldBook == other.worldBook &&
        avatarPath == other.avatarPath &&
        createdAt == other.createdAt &&
        updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        description,
        personality,
        scenario,
        firstMessage,
        messageExample,
        creatorNotes,
        systemPrompt,
        postHistoryInstructions,
        Object.hashAll(alternateGreetings),
        Object.hashAll(tags),
        creator,
        characterVersion,
        worldBook,
        avatarPath,
        createdAt,
        updatedAt,
      );
}
