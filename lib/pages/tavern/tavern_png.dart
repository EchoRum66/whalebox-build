import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// PNG 角色卡编解码（纯 dart:io 字节操作，不依赖图像库）。
///
/// 卡面数据存在 PNG 的 tEXt / iTXt 冗余块里：
/// - `chara`：SillyTavern v2 卡（base64 后的 UTF-8 JSON）
/// - `ccv3`：v3 卡，存在时优先使用
///
/// 所有解析路径都不抛异常：坏块、坏 CRC、坏 base64 一律退化。

const List<int> _pngSignature = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
];

/// PNG 卡里读出来的载荷。
class PngCardData {
  const PngCardData({this.charaJson, this.ccv3Json});

  /// tEXt/iTXt 关键字 `chara` 的内容（v2 JSON 字符串）。
  final String? charaJson;

  /// tEXt/iTXt 关键字 `ccv3` 的内容（v3 JSON 字符串）。
  final String? ccv3Json;

  /// 优先 v3，其次 v2。
  String? get preferredJson => ccv3Json ?? charaJson;

  bool get isEmpty => preferredJson == null;

  @override
  String toString() => 'PngCardData(chara: ${charaJson != null}, '
      'ccv3: ${ccv3Json != null})';
}

/// 是否是 PNG 字节（8 字节魔数）。
bool isPngBytes(Uint8List bytes) {
  if (bytes.length < _pngSignature.length) {
    return false;
  }
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) {
      return false;
    }
  }
  return true;
}

Uint32List? _crcTableCache;

Uint32List _crcTable() {
  final cached = _crcTableCache;
  if (cached != null) {
    return cached;
  }
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      if ((c & 1) == 1) {
        c = 0xEDB88320 ^ (c >> 1);
      } else {
        c = c >> 1;
      }
    }
    table[n] = c;
  }
  _crcTableCache = table;
  return table;
}

/// 标准 CRC-32（多项式 0xEDB88320，初值/终值取反）。
int pngCrc32(List<int> bytes) {
  final table = _crcTable();
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc = table[(crc ^ byte) & 0xFF] ^ (crc >> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

Uint8List _chunk(String type, List<int> data) {
  final typeBytes = ascii.encode(type);
  final out = Uint8List(12 + data.length);
  final header = ByteData.sublistView(out);
  header.setUint32(0, data.length, Endian.big);
  out.setRange(4, 8, typeBytes);
  out.setRange(8, 8 + data.length, data);
  final crc = pngCrc32(out.sublist(4, 8 + data.length));
  header.setUint32(8 + data.length, crc, Endian.big);
  return out;
}

String? _decodePayload(List<int> bytes) {
  if (bytes.isEmpty) {
    return null;
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  final compact = text.replaceAll(RegExp(r'\s'), '');
  if (compact.isEmpty) {
    return null;
  }
  // 规范用法是 base64(UTF-8 JSON)；也兼容直接写 UTF-8 JSON 的第三方卡。
  final looksBase64 = RegExp(r'^[A-Za-z0-9+/=_-]+$').hasMatch(compact);
  if (looksBase64) {
    try {
      final padded = compact.padRight(
        compact.length + (4 - compact.length % 4) % 4,
        '=',
      );
      final decoded = base64.decode(base64.normalize(padded));
      final json = utf8.decode(decoded, allowMalformed: true).trim();
      if (json.startsWith('{')) {
        return json;
      }
    } on Object {
      // 落到明文分支。
    }
  }
  final trimmed = text.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String? _readTextChunk(List<int> data) {
  final separator = data.indexOf(0);
  if (separator <= 0) {
    return null;
  }
  return _decodePayload(data.sublist(separator + 1));
}

String? _readItxtChunk(List<int> data) {
  final keywordEnd = data.indexOf(0);
  if (keywordEnd < 0 || keywordEnd + 3 > data.length) {
    return null;
  }
  final compressionFlag = data[keywordEnd + 1];
  final languageEnd = data.indexOf(0, keywordEnd + 3);
  if (languageEnd < 0) {
    return null;
  }
  final translatedEnd = data.indexOf(0, languageEnd + 1);
  if (translatedEnd < 0) {
    return null;
  }
  var payload = data.sublist(translatedEnd + 1);
  if (compressionFlag == 1) {
    try {
      payload = ZLibCodec().decode(payload);
    } on Object {
      return null;
    }
  }
  return _decodePayload(payload);
}

/// 遍历 PNG chunk，读出 chara / ccv3 两个关键字。
///
/// 非 PNG 字节返回 null；块长度越界、CRC 不匹配只记录并跳过，不抛异常。
PngCardData? readCardChunks(Uint8List bytes) {
  if (!isPngBytes(bytes)) {
    return null;
  }
  final view = ByteData.sublistView(bytes);
  var offset = _pngSignature.length;
  String? chara;
  String? ccv3;
  while (offset + 12 <= bytes.length) {
    final length = view.getUint32(offset, Endian.big);
    final typeStart = offset + 4;
    final dataStart = offset + 8;
    if (dataStart + length + 4 > bytes.length) {
      break;
    }
    final type = String.fromCharCodes(bytes.sublist(typeStart, typeStart + 4));
    if (type == 'IEND') {
      break;
    }
    if (type == 'tEXt' || type == 'iTXt') {
      final data = bytes.sublist(dataStart, dataStart + length);
      final keywordEnd = data.indexOf(0);
      if (keywordEnd > 0) {
        final keyword = ascii.decode(
          data.sublist(0, keywordEnd),
          allowInvalid: true,
        );
        if (keyword == 'chara' || keyword == 'ccv3') {
          final value =
              type == 'tEXt' ? _readTextChunk(data) : _readItxtChunk(data);
          if (value != null) {
            if (keyword == 'ccv3') {
              ccv3 = value;
            } else {
              chara = value;
            }
          }
        }
      }
    }
    offset = dataStart + length + 4;
  }
  if (chara == null && ccv3 == null) {
    return null;
  }
  return PngCardData(charaJson: chara, ccv3Json: ccv3);
}

/// tEXt 只允许 Latin-1，所以卡数据先 base64（纯 ASCII）。
Uint8List _cardTextChunk(String keyword, String json) {
  final payload = base64.encode(utf8.encode(json));
  return _chunk(
    'tEXt',
    <int>[...ascii.encode(keyword), 0, ...ascii.encode(payload)],
  );
}

/// 生成纯 Dart 的渐变占位 PNG（8-bit RGB，每行 filter 0）。
Uint8List encodeGradientPng(int width, int height) {
  final w = width.clamp(1, 4096);
  final h = height.clamp(1, 4096);
  final raw = Uint8List(h * (1 + w * 3));
  var p = 0;
  for (var y = 0; y < h; y++) {
    raw[p++] = 0; // filter type 0: None
    final fy = h == 1 ? 0.0 : y / (h - 1);
    for (var x = 0; x < w; x++) {
      final fx = w == 1 ? 0.0 : x / (w - 1);
      final glow = (1 - fx) * (1 - fy);
      raw[p++] = (28 + 96 * fx + 40 * glow).round().clamp(0, 255);
      raw[p++] = (24 + 62 * fy + 30 * glow).round().clamp(0, 255);
      raw[p++] = (74 + 120 * glow + 40 * (1 - fy)).round().clamp(0, 255);
    }
  }
  final idat = ZLibCodec(level: 6).encode(raw);
  final ihdr = Uint8List(13);
  final ihdrView = ByteData.sublistView(ihdr);
  ihdrView.setUint32(0, w, Endian.big);
  ihdrView.setUint32(4, h, Endian.big);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 2; // color type: truecolor RGB
  ihdr[10] = 0; // compression
  ihdr[11] = 0; // filter
  ihdr[12] = 0; // interlace
  final out = BytesBuilder(copy: false)
    ..add(_pngSignature)
    ..add(_chunk('IHDR', ihdr))
    ..add(_chunk('IDAT', idat))
    ..add(_chunk('IEND', const <int>[]));
  return out.toBytes();
}

/// 把 tEXt 块插到 IHDR 之后（PNG 规范要求 IHDR 必须是第一个块）。
Uint8List _insertAfterHeader(Uint8List png, List<Uint8List> chunks) {
  if (!isPngBytes(png) || png.length < 33) {
    return png;
  }
  final view = ByteData.sublistView(png);
  final ihdrLength = view.getUint32(8, Endian.big);
  final ihdrEnd = 8 + 12 + ihdrLength;
  if (ihdrEnd > png.length) {
    return png;
  }
  final builder = BytesBuilder(copy: false)..add(png.sublist(0, ihdrEnd));
  for (final chunk in chunks) {
    builder.add(chunk);
  }
  builder.add(png.sublist(ihdrEnd));
  return builder.toBytes();
}

/// 生成一张带卡数据的 PNG。
///
/// [avatarBytes] 是已有的 PNG 时原样复用其像素块，只插入卡块；
/// 不是 PNG 或为空时，用纯 Dart 生成的渐变占位图作底。
Uint8List buildCardPng({
  required String json,
  required int width,
  required int height,
  Uint8List? avatarBytes,
  String? ccv3Json,
}) {
  final w = width <= 0 ? 512 : width;
  final h = height <= 0 ? 768 : height;
  final base = avatarBytes != null && isPngBytes(avatarBytes)
      ? avatarBytes
      : encodeGradientPng(w, h);
  final chunks = <Uint8List>[_cardTextChunk('chara', json)];
  if (ccv3Json != null && ccv3Json.isNotEmpty) {
    chunks.add(_cardTextChunk('ccv3', ccv3Json));
  }
  return _insertAfterHeader(base, chunks);
}
