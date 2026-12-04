import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/pages/tavern/tavern_png.dart';

const List<int> _signature = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
];

Uint8List _chunk(String type, List<int> data) {
  final out = Uint8List(12 + data.length);
  final view = ByteData.sublistView(out);
  view.setUint32(0, data.length, Endian.big);
  out.setRange(4, 8, ascii.encode(type));
  out.setRange(8, 8 + data.length, data);
  final crc = pngCrc32(out.sublist(4, 8 + data.length));
  view.setUint32(8 + data.length, crc, Endian.big);
  return out;
}

Uint8List _ihdrData(int width, int height) {
  final data = Uint8List(13);
  final view = ByteData.sublistView(data);
  view.setUint32(0, width, Endian.big);
  view.setUint32(4, height, Endian.big);
  data[8] = 8;
  data[9] = 2;
  return data;
}

/// 一张最小可用 PNG（1x1 红色像素）。
Uint8List _tinyPng() {
  final idat = ZLibCodec().encode(<int>[0, 255, 0, 0]);
  final builder = BytesBuilder(copy: false)
    ..add(_signature)
    ..add(_chunk('IHDR', _ihdrData(1, 1)))
    ..add(_chunk('IDAT', idat))
    ..add(_chunk('IEND', const <int>[]));
  return builder.toBytes();
}

Uint8List _textChunkRaw(String keyword, String text) {
  return _chunk('tEXt', <int>[
    ...ascii.encode(keyword),
    0,
    ...latin1.encode(text),
  ]);
}

Uint8List _itxtChunkRaw(
  String keyword,
  String payload, {
  bool compressed = false,
}) {
  final body = compressed
      ? ZLibCodec().encode(utf8.encode(payload))
      : utf8.encode(payload);
  return _chunk('iTXt', <int>[
    ...ascii.encode(keyword),
    0,
    compressed ? 1 : 0,
    0,
    ...ascii.encode('zh'),
    0,
    0,
    ...body,
  ]);
}

class _RawChunk {
  _RawChunk(this.type, this.data, this.crc);

  final String type;
  final List<int> data;
  final int crc;
}

List<_RawChunk> _chunksOf(Uint8List png) {
  final view = ByteData.sublistView(png);
  final out = <_RawChunk>[];
  var offset = 8;
  while (offset + 12 <= png.length) {
    final length = view.getUint32(offset, Endian.big);
    final typeStart = offset + 4;
    final dataStart = offset + 8;
    if (dataStart + length + 4 > png.length) {
      break;
    }
    final type = ascii.decode(png.sublist(typeStart, typeStart + 4));
    final data = png.sublist(dataStart, dataStart + length);
    final crc = view.getUint32(dataStart + length, Endian.big);
    out.add(_RawChunk(type, data, crc));
    offset = dataStart + length + 4;
  }
  return out;
}

/// 替换（或追加）某个 tEXt 关键字的内容，并重建所有块。
Uint8List _replaceTextChunk(Uint8List png, String keyword, String newText) {
  final chunks = _chunksOf(png);
  final builder = BytesBuilder(copy: false)..add(_signature);
  var replaced = false;
  for (final chunk in chunks) {
    if (chunk.type == 'tEXt' && !replaced) {
      final separator = chunk.data.indexOf(0);
      final existing = separator > 0
          ? ascii.decode(chunk.data.sublist(0, separator))
          : '';
      if (existing == keyword) {
        builder.add(_textChunkRaw(keyword, base64.encode(utf8.encode(newText))));
        replaced = true;
        continue;
      }
    }
    builder.add(_chunk(chunk.type, chunk.data));
  }
  if (!replaced) {
    builder.add(_textChunkRaw(keyword, base64.encode(utf8.encode(newText))));
  }
  return builder.toBytes();
}

void main() {
  group('CRC32', () {
    test('IEND 空块的标准 CRC 是 0xAE426082', () {
      expect(pngCrc32(ascii.encode('IEND')), 0xAE426082);
    });

    test('空输入与不同输入的 CRC', () {
      expect(pngCrc32(const <int>[]), 0);
      expect(
        pngCrc32(ascii.encode('IHDR')),
        isNot(pngCrc32(ascii.encode('IDAT'))),
      );
    });
  });

  group('生成 PNG', () {
    test('生成卡的每个块 CRC 都正确', () {
      final png = buildCardPng(
        json: '{"name":"测试"}',
        width: 24,
        height: 24,
      );
      expect(isPngBytes(png), isTrue);
      final chunks = _chunksOf(png);
      expect(chunks.first.type, 'IHDR');
      expect(chunks.last.type, 'IEND');
      for (final chunk in chunks) {
        final expected = pngCrc32(<int>[
          ...ascii.encode(chunk.type),
          ...chunk.data,
        ]);
        expect(chunk.crc, expected, reason: 'chunk ${chunk.type} CRC 不匹配');
      }
      expect(chunks.any((c) => c.type == 'IDAT'), isTrue);
    });

    test('生成 → 读回：JSON 与原文一致（含中文）', () {
      const json = '{"name":"灯塔","description":"守着一座不灭的灯。"}';
      final png = buildCardPng(json: json, width: 32, height: 48);
      final data = readCardChunks(png);
      expect(data, isNotNull);
      expect(data!.charaJson, json);
      expect(data.ccv3Json, isNull);
      expect(data.preferredJson, json);
    });

    test('同时写入 ccv3 时优先返回 ccv3', () {
      final png = buildCardPng(
        json: '{"name":"v2 内容"}',
        ccv3Json: '{"name":"v3 内容"}',
        width: 16,
        height: 16,
      );
      final data = readCardChunks(png);
      expect(data, isNotNull);
      expect(data!.ccv3Json, '{"name":"v3 内容"}');
      expect(data.preferredJson, '{"name":"v3 内容"}');
    });

    test('给了 PNG 头像时复用其像素块，只插入卡块', () {
      final avatar = _tinyPng();
      final png = buildCardPng(
        json: '{"name":"带头像"}',
        width: 512,
        height: 768,
        avatarBytes: avatar,
      );
      final chunks = _chunksOf(png);
      final ihdr = chunks.first;
      expect(ihdr.data.length, 13);
      // IHDR 尺寸仍是头像自己的 1x1，说明没有重新绘制。
      final view = ByteData.sublistView(Uint8List.fromList(ihdr.data));
      expect(view.getUint32(0, Endian.big), 1);
      expect(view.getUint32(4, Endian.big), 1);
      expect(readCardChunks(png)!.charaJson, '{"name":"带头像"}');
    });

    test('头像不是 PNG 时退回渐变底图', () {
      final jpegish = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
      final png = buildCardPng(
        json: '{"name":"坏头像"}',
        width: 8,
        height: 8,
        avatarBytes: jpegish,
      );
      expect(isPngBytes(png), isTrue);
      final view = ByteData.sublistView(png);
      expect(view.getUint32(16, Endian.big), 8);
      expect(view.getUint32(20, Endian.big), 8);
      expect(readCardChunks(png)!.charaJson, '{"name":"坏头像"}');
    });

    test('encodeGradientPng 是合法 PNG', () {
      final png = encodeGradientPng(10, 6);
      expect(isPngBytes(png), isTrue);
      final chunks = _chunksOf(png);
      expect(chunks.map((c) => c.type).toList(), <String>[
        'IHDR',
        'IDAT',
        'IEND',
      ]);
      // 没有卡块时解析结果为 null。
      expect(readCardChunks(png), isNull);
    });
  });

  group('读取边界', () {
    test('非 PNG 字节返回 null', () {
      expect(readCardChunks(Uint8List(0)), isNull);
      expect(
        readCardChunks(Uint8List.fromList(utf8.encode('{"name":"普通 JSON"}'))),
        isNull,
      );
      expect(
        readCardChunks(Uint8List.fromList(<int>[0x89, 0x50, 0x4E])),
        isNull,
      );
    });

    test('没有卡块的合法 PNG 返回 null', () {
      expect(readCardChunks(_tinyPng()), isNull);
    });

    test('iTXt 未压缩路径正确解析', () {
      const json = '{"name":"iTXt 未压缩","tags":["a"]}';
      final payload = base64.encode(utf8.encode(json));
      final png = Uint8List.fromList(<int>[
        ..._signature,
        ..._chunk('IHDR', _ihdrData(1, 1)),
        ..._itxtChunkRaw('chara', payload),
        ..._chunk('IEND', const <int>[]),
      ]);
      final data = readCardChunks(png);
      expect(data, isNotNull);
      expect(data!.charaJson, json);
    });

    test('iTXt 压缩路径正确解析', () {
      const json = '{"name":"iTXt 压缩"}';
      final payload = base64.encode(utf8.encode(json));
      final png = Uint8List.fromList(<int>[
        ..._signature,
        ..._chunk('IHDR', _ihdrData(1, 1)),
        ..._itxtChunkRaw('chara', payload, compressed: true),
        ..._chunk('IEND', const <int>[]),
      ]);
      expect(readCardChunks(png)!.charaJson, json);
    });

    test('iTXt 的 ccv3 优先于 tEXt 的 chara', () {
      final png = Uint8List.fromList(<int>[
        ..._signature,
        ..._chunk('IHDR', _ihdrData(1, 1)),
        ..._textChunkRaw('chara', base64.encode(utf8.encode('{"name":"v2"}'))),
        ..._itxtChunkRaw(
          'ccv3',
          base64.encode(utf8.encode('{"name":"v3"}')),
        ),
        ..._chunk('IEND', const <int>[]),
      ]);
      final data = readCardChunks(png);
      expect(data!.charaJson, '{"name":"v2"}');
      expect(data.preferredJson, '{"name":"v3"}');
    });

    test('手工替换 chara 数据后仍能读出（宽容解析）', () {
      final original = buildCardPng(json: '{"name":"原始"}', width: 8, height: 8);
      const replacement = '{"name":"被替换成完全不同的内容","tags":["x"]}';
      final replaced = _replaceTextChunk(original, 'chara', replacement);
      final data = readCardChunks(replaced);
      expect(data, isNotNull);
      expect(data!.charaJson, replacement);
    });

    test('明文 JSON（未 base64）也能读出来', () {
      // tEXt 只能装 Latin-1，所以这里用纯 ASCII 的明文 JSON 验证回落路径。
      final png = Uint8List.fromList(<int>[
        ..._signature,
        ..._chunk('IHDR', _ihdrData(1, 1)),
        ..._textChunkRaw('chara', '{"name":"plain"}'),
        ..._chunk('IEND', const <int>[]),
      ]);
      expect(readCardChunks(png)!.charaJson, '{"name":"plain"}');
    });

    test('坏 base64 / 坏压缩数据不抛异常', () {
      final badBase64 = Uint8List.fromList(<int>[
        ..._signature,
        ..._chunk('IHDR', _ihdrData(1, 1)),
        ..._textChunkRaw('chara', '!!!not-base64!!!'),
        ..._chunk('IEND', const <int>[]),
      ]);
      expect(() => readCardChunks(badBase64), returnsNormally);

      final badZlib = Uint8List.fromList(<int>[
        ..._signature,
        ..._chunk('IHDR', _ihdrData(1, 1)),
        ..._chunk('iTXt', <int>[
          ...ascii.encode('chara'),
          0,
          1,
          0,
          0,
          0,
          ...utf8.encode('这不是 zlib 数据'),
        ]),
        ..._chunk('IEND', const <int>[]),
      ]);
      expect(() => readCardChunks(badZlib), returnsNormally);
      expect(readCardChunks(badZlib), isNull);
    });

    test('截断的 PNG 不抛异常', () {
      final png = buildCardPng(json: '{"name":"截断"}', width: 8, height: 8);
      final truncated = Uint8List.sublistView(png, 0, png.length - 10);
      expect(() => readCardChunks(truncated), returnsNormally);
      expect(
        () => readCardChunks(Uint8List.fromList(truncated)),
        returnsNormally,
      );
    });
  });
}
