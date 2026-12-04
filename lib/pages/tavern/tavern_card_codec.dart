import 'dart:convert';
import 'dart:typed_data';

import 'tavern_models.dart';
import 'tavern_png.dart';

/// 角色卡导入 / 导出的统一入口：JSON、PNG 卡、字节嗅探都从这里走。
///
/// 因为外部卡来源不可控，所有解码失败都返回 null，由界面提示「这不是一张卡」。
class TavernCardCodec {
  TavernCardCodec._();

  static const String charaKeyword = 'chara';
  static const String ccv3Keyword = 'ccv3';

  /// 导出 JSON 文本；[flat] 为 true 时写平铺 v2，否则写 v3 包装。
  static String encodeJson(TavernCard card, {bool flat = true}) {
    final payload = flat ? card.toFlatJson() : card.toJson();
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static Uint8List encodeJsonBytes(TavernCard card, {bool flat = true}) {
    return Uint8List.fromList(utf8.encode(encodeJson(card, flat: flat)));
  }

  /// 解析 JSON 文本，容忍 BOM、前后空白、以及 [数组包一张卡] 的写法。
  static TavernCard? decodeJsonString(String raw) {
    final text = raw.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) {
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on Object {
      return null;
    }
    return _fromDecoded(decoded);
  }

  static TavernCard? _fromDecoded(Object? decoded) {
    try {
      if (decoded is Map) {
        return TavernCard.fromAnyJson(decoded);
      }
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            return TavernCard.fromAnyJson(item);
          }
        }
      }
    } on Object {
      return null;
    }
    return null;
  }

  static TavernCard? decodeJsonBytes(Uint8List bytes) {
    if (bytes.isEmpty) {
      return null;
    }
    return decodeJsonString(utf8.decode(bytes, allowMalformed: true));
  }

  /// 从 PNG 卡里取卡数据（ccv3 优先于 chara）。
  static TavernCard? decodePngBytes(Uint8List bytes) {
    final data = readCardChunks(bytes);
    final json = data?.preferredJson;
    if (json == null) {
      return null;
    }
    return decodeJsonString(json);
  }

  /// 按扩展名与内容嗅探选择解析器。
  static TavernCard? decodeAny(Uint8List bytes, {String? fileName}) {
    if (bytes.isEmpty) {
      return null;
    }
    if (isPngBytes(bytes)) {
      final fromPng = decodePngBytes(bytes);
      if (fromPng != null) {
        return fromPng;
      }
    }
    final lower = (fileName ?? '').toLowerCase();
    if (lower.endsWith('.png')) {
      // 扩展名说是 PNG 但魔数不对：仍然试一次 PNG 块解析，再退回 JSON。
      final fromPng = decodePngBytes(bytes);
      if (fromPng != null) {
        return fromPng;
      }
    }
    return decodeJsonBytes(bytes);
  }

  /// 生成 PNG 卡：优先 v3 载荷，同时保留 v2 兼容块。
  static Uint8List buildPng(
    TavernCard card, {
    Uint8List? avatarBytes,
    int width = 512,
    int height = 768,
  }) {
    return buildCardPng(
      json: encodeJson(card, flat: true),
      ccv3Json: encodeJson(card, flat: false),
      width: width,
      height: height,
      avatarBytes: avatarBytes,
    );
  }

  /// 生成一个安全的文件名（去掉路径分隔符与保留字符）。
  static String suggestedFileName(
    TavernCard card, {
    required String extension,
  }) {
    final raw = card.name.trim();
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final base = cleaned.isEmpty ? 'tavern_card' : cleaned;
    final clipped = base.length > 40 ? base.substring(0, 40) : base;
    return '$clipped.$extension';
  }
}
