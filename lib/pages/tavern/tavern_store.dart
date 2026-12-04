import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'tavern_card_codec.dart';
import 'tavern_models.dart';
import 'tavern_png.dart';

/// 带中文 message 的存储异常，界面可直接展示 [message]。
class TavernStorageException implements Exception {
  TavernStorageException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// 酒馆的磁盘存储：
/// `应用文档目录/whalebox/tavern/cards/<id>.json` + `.../avatars/<id>.png`。
class TavernStore {
  TavernStore({Directory? rootDirectory}) : _injectedRoot = rootDirectory;

  final Directory? _injectedRoot;
  Future<Directory>? _rootFuture;

  Future<Directory> root() {
    final injected = _injectedRoot;
    if (injected != null) {
      return _ensureDirectory(injected, '无法访问酒馆目录');
    }
    return _rootFuture ??= _resolveRoot();
  }

  Future<Directory> _resolveRoot() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final separator = Platform.pathSeparator;
      final dir = Directory(
        '${docs.path}${separator}whalebox${separator}tavern',
      );
      await dir.create(recursive: true);
      return dir;
    } on Object catch (error) {
      throw TavernStorageException('无法定位应用文档目录：$error', error);
    }
  }

  Future<Directory> _ensureDirectory(Directory dir, String message) async {
    try {
      await dir.create(recursive: true);
      return dir;
    } on Object catch (error) {
      throw TavernStorageException('$message：$error', error);
    }
  }

  Future<Directory> cardsDirectory() async {
    final base = await root();
    return _ensureDirectory(
      Directory('${base.path}${Platform.pathSeparator}cards'),
      '无法创建角色卡目录',
    );
  }

  Future<Directory> avatarsDirectory() async {
    final base = await root();
    return _ensureDirectory(
      Directory('${base.path}${Platform.pathSeparator}avatars'),
      '无法创建头像目录',
    );
  }

  Future<File?> avatarFileFor(String id) async {
    if (id.isEmpty) {
      return null;
    }
    try {
      final dir = await avatarsDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$id.png');
      return await file.exists() ? file : null;
    } on Object {
      return null;
    }
  }

  /// 读出头像字节，没有则返回 null。
  Future<Uint8List?> readAvatar(String? avatarPath) async {
    if (avatarPath == null || avatarPath.isEmpty) {
      return null;
    }
    try {
      final file = File(avatarPath);
      if (!await file.exists()) {
        return null;
      }
      return await file.readAsBytes();
    } on Object {
      return null;
    }
  }

  /// 读取全部角色卡（按更新时间倒序）。
  Future<List<TavernCard>> loadCards() async {
    try {
      final dir = await cardsDirectory();
      if (!await dir.exists()) {
        return <TavernCard>[];
      }
      final cards = <TavernCard>[];
      await for (final entity in dir.list()) {
        if (entity is! File) {
          continue;
        }
        if (!entity.path.toLowerCase().endsWith('.json')) {
          continue;
        }
        try {
          final bytes = await entity.readAsBytes();
          final card = TavernCardCodec.decodeJsonBytes(bytes);
          if (card == null) {
            continue;
          }
          final fallbackId = _idFromPath(entity.path);
          final id = card.id.isEmpty ? fallbackId : card.id;
          final avatar = await avatarFileFor(id);
          cards.add(card.copyWith(id: id, avatarPath: avatar?.path));
        } on Object {
          // 单张坏卡不应该影响整库加载。
          continue;
        }
      }
      cards.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return cards;
    } on TavernStorageException {
      rethrow;
    } on Object catch (error) {
      throw TavernStorageException('读取角色卡失败：$error', error);
    }
  }

  /// 写入（或覆盖）一张卡；[avatarBytes] 非空时同时落头像。
  Future<TavernCard> saveCard(
    TavernCard card, {
    Uint8List? avatarBytes,
  }) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final id = card.id.isEmpty ? generateCardId(card.name) : card.id;
      var saved = card.copyWith(
        id: id,
        createdAt: card.createdAt == 0 ? now : card.createdAt,
        updatedAt: now,
      );
      if (avatarBytes != null && avatarBytes.isNotEmpty) {
        final file = await _writeAvatar(id, avatarBytes);
        saved = saved.copyWith(avatarPath: file.path);
      } else if (saved.avatarPath == null) {
        final existing = await avatarFileFor(id);
        saved = saved.copyWith(avatarPath: existing?.path);
      }
      final dir = await cardsDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$id.json');
      await file.writeAsString(jsonEncode(saved.toJson()), flush: true);
      return saved;
    } on TavernStorageException {
      rethrow;
    } on Object catch (error) {
      throw TavernStorageException('保存角色卡失败：$error', error);
    }
  }

  Future<File> _writeAvatar(String id, Uint8List bytes) async {
    final dir = await avatarsDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}$id.png');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 删除卡片与头像，缺失的文件当作已删除。
  Future<void> deleteCard(String id) async {
    if (id.isEmpty) {
      return;
    }
    try {
      final dir = await cardsDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$id.json');
      if (await file.exists()) {
        await file.delete();
      }
      final avatar = await avatarFileFor(id);
      if (avatar != null && await avatar.exists()) {
        await avatar.delete();
      }
    } on TavernStorageException {
      rethrow;
    } on Object catch (error) {
      throw TavernStorageException('删除角色卡失败：$error', error);
    }
  }

  String _idFromPath(String path) {
    final name = path.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }
}

/// 用 sha1(name + 时间 + 随机) 生成 16 位十六进制 id。
String generateCardId(String name) {
  final seed =
      '$name|${DateTime.now().microsecondsSinceEpoch}|${Random().nextInt(1 << 31)}';
  final digest = sha1.convert(utf8.encode(seed)).toString();
  return digest.substring(0, 16);
}

final Provider<TavernStore> tavernStoreProvider = Provider<TavernStore>(
  (ref) => TavernStore(),
);

/// 角色卡列表状态；写操作统一走这里，成功后立即刷新内存列表。
class TavernCardsNotifier extends AsyncNotifier<List<TavernCard>> {
  @override
  Future<List<TavernCard>> build() {
    return ref.read(tavernStoreProvider).loadCards();
  }

  List<TavernCard> get _current {
    final current = switch (state) {
      AsyncData<List<TavernCard>>(:final value) => value,
      _ => const <TavernCard>[],
    };
    return current;
  }

  Future<TavernCard> create(TavernCard draft, {Uint8List? avatarBytes}) async {
    final saved = await ref
        .read(tavernStoreProvider)
        .saveCard(draft, avatarBytes: avatarBytes);
    _merge(saved);
    return saved;
  }

  /// 覆盖已有卡（与 `AsyncNotifier.update` 同名会冲突，故命名为 updateCard）。
  Future<TavernCard> updateCard(TavernCard card, {Uint8List? avatarBytes}) {
    return create(card, avatarBytes: avatarBytes);
  }

  Future<void> delete(String id) async {
    await ref.read(tavernStoreProvider).deleteCard(id);
    final next = _current.where((card) => card.id != id).toList();
    state = AsyncData<List<TavernCard>>(next);
  }

  /// 从 PNG / JSON 字节导入一张新卡；PNG 的像素同时作为头像。
  Future<TavernCard> importBytes(Uint8List bytes, {String? fileName}) async {
    final decoded = TavernCardCodec.decodeAny(bytes, fileName: fileName);
    if (decoded == null) {
      throw TavernStorageException('无法识别这张卡：既不是标准 JSON，也没有 PNG 卡数据');
    }
    final usedIds = _current.map((card) => card.id).toSet();
    final draft = decoded.id.isEmpty || usedIds.contains(decoded.id)
        ? decoded.copyWith(id: '')
        : decoded;
    final avatarBytes = isPngBytes(bytes) ? bytes : null;
    return create(draft, avatarBytes: avatarBytes);
  }

  Future<void> reload() async {
    state = const AsyncLoading<List<TavernCard>>();
    state = await AsyncValue.guard<List<TavernCard>>(
      () => ref.read(tavernStoreProvider).loadCards(),
    );
  }

  void _merge(TavernCard saved) {
    final next = <TavernCard>[
      ..._current.where((card) => card.id != saved.id),
      saved,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    state = AsyncData<List<TavernCard>>(next);
  }
}

final AsyncNotifierProvider<TavernCardsNotifier, List<TavernCard>>
    tavernCardsProvider =
    AsyncNotifierProvider<TavernCardsNotifier, List<TavernCard>>(
  TavernCardsNotifier.new,
);
