import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/pages/tavern/tavern_card_codec.dart';
import 'package:whalebox/pages/tavern/tavern_models.dart';
import 'package:whalebox/pages/tavern/tavern_png.dart';

void main() {
  const sample = TavernCard(
    id: 'deadbeefdeadbeef',
    name: '雨夜旅人',
    description: '在雨里走了很久的人。',
    personality: '沉默，但会记住每一个给过伞的人。',
    scenario: '午夜的车站。',
    firstMessage: '你也在等末班车？',
    messageExample: '{{user}}：你在等谁？\n{{char}}：不知道。',
    creatorNotes: '测试用卡',
    systemPrompt: '保持克制。',
    postHistoryInstructions: '不要跳出角色。',
    alternateGreetings: <String>['雨停了。', '你迟到了。'],
    tags: <String>['都市', '治愈'],
    creator: 'whalebox',
    characterVersion: '1.0',
    worldBook: WorldBook(
      name: '车站',
      entries: <WorldEntry>[
        WorldEntry(
          keys: <String>['末班车'],
          content: '末班车永远不来。',
          insertionOrder: 3,
        ),
      ],
    ),
    createdAt: 1700000000000,
    updatedAt: 1700000002000,
  );

  group('JSON 编解码', () {
    test('平铺 v2 文本往返一致', () {
      final text = TavernCardCodec.encodeJson(sample);
      final decoded = TavernCardCodec.decodeJsonString(text);
      expect(decoded, isNotNull);
      expect(decoded!.name, sample.name);
      expect(decoded.firstMessage, sample.firstMessage);
      expect(decoded.alternateGreetings, sample.alternateGreetings);
      expect(decoded.worldBook, sample.worldBook);
      expect(decoded.id, sample.id);
    });

    test('v3 包装文本往返一致', () {
      final text = TavernCardCodec.encodeJson(sample, flat: false);
      expect(text.contains('chara_card_v3'), isTrue);
      final decoded = TavernCardCodec.decodeJsonString(text);
      expect(decoded, isNotNull);
      expect(decoded!.tags, sample.tags);
      expect(decoded.characterVersion, sample.characterVersion);
    });

    test('容忍 BOM 与前后空白', () {
      final text = '\uFEFF  ${TavernCardCodec.encodeJson(sample)}  \n';
      expect(TavernCardCodec.decodeJsonString(text)?.name, sample.name);
    });

    test('容忍数组包一张卡', () {
      final text = jsonEncode(<Object?>[sample.toFlatJson()]);
      expect(TavernCardCodec.decodeJsonString(text)?.name, sample.name);
    });

    test('非 JSON 输入返回 null 而不是抛异常', () {
      expect(TavernCardCodec.decodeJsonString(''), isNull);
      expect(TavernCardCodec.decodeJsonString('not json at all'), isNull);
      expect(TavernCardCodec.decodeJsonString('[]'), isNull);
      expect(TavernCardCodec.decodeJsonString('123'), isNull);
      expect(TavernCardCodec.decodeJsonString('null'), isNull);
    });

    test('字段类型全错的 JSON 仍能解析成卡', () {
      final text = jsonEncode(<String, dynamic>{
        'name': <int>[1, 2],
        'description': 3.5,
        'tags': <String, dynamic>{'a': 1},
        'character_book': 12,
        'first_mes': false,
      });
      final card = TavernCardCodec.decodeJsonString(text);
      expect(card, isNotNull);
      expect(card!.name, '1\n2');
      expect(card.description, '3.5');
      expect(card.tags, isEmpty);
      expect(card.worldBook, isNull);
      expect(card.firstMessage, 'false');
    });

    test('decodeJsonBytes 处理中文 UTF-8', () {
      final bytes = Uint8List.fromList(
        utf8.encode(TavernCardCodec.encodeJson(sample)),
      );
      expect(TavernCardCodec.decodeJsonBytes(bytes)?.name, sample.name);
      expect(TavernCardCodec.decodeJsonBytes(Uint8List(0)), isNull);
    });
  });

  group('PNG 卡', () {
    test('buildPng 同时写入 chara 与 ccv3', () {
      final png = TavernCardCodec.buildPng(sample, width: 24, height: 24);
      expect(isPngBytes(png), isTrue);
      final data = readCardChunks(png);
      expect(data, isNotNull);
      expect(data!.charaJson, isNotNull);
      expect(data.ccv3Json, isNotNull);
      // chara 里是平铺 v2，名字直接可见。
      expect(jsonDecode(data.charaJson!)['name'], sample.name);
      // ccv3 里是 v3 包装，名字在 data 下。
      expect(jsonDecode(data.ccv3Json!)['spec'], 'chara_card_v3');
      expect(jsonDecode(data.ccv3Json!)['data']['name'], sample.name);
    });

    test('decodePngBytes 还原成卡', () {
      final png = TavernCardCodec.buildPng(sample, width: 16, height: 16);
      final card = TavernCardCodec.decodePngBytes(png);
      expect(card, isNotNull);
      expect(card!.name, sample.name);
      expect(card.tags, sample.tags);
      expect(card.worldBook!.entries.first.keys, <String>['末班车']);
    });

    test('没有卡块的 PNG 返回 null', () {
      final png = encodeGradientPng(4, 4);
      expect(TavernCardCodec.decodePngBytes(png), isNull);
    });
  });

  group('decodeAny 嗅探', () {
    test('PNG 字节走 PNG 解析', () {
      final png = TavernCardCodec.buildPng(sample, width: 8, height: 8);
      final card = TavernCardCodec.decodeAny(png, fileName: '随便改个名字.txt');
      expect(card?.name, sample.name);
    });

    test('JSON 字节走 JSON 解析', () {
      final bytes = TavernCardCodec.encodeJsonBytes(sample);
      final card = TavernCardCodec.decodeAny(bytes, fileName: 'card.json');
      expect(card?.name, sample.name);
    });

    test('扩展名是 png 但内容是 JSON 时仍退回 JSON 解析', () {
      final bytes = TavernCardCodec.encodeJsonBytes(sample);
      final card = TavernCardCodec.decodeAny(bytes, fileName: '伪装.png');
      expect(card?.name, sample.name);
    });

    test('垃圾字节返回 null', () {
      expect(
        TavernCardCodec.decodeAny(Uint8List.fromList(<int>[1, 2, 3, 4])),
        isNull,
      );
      expect(TavernCardCodec.decodeAny(Uint8List(0)), isNull);
    });
  });

  group('文件名', () {
    test('去掉路径分隔符与非法字符', () {
      const card = TavernCard(name: ' 灯塔/看守人: 第一季? ');
      expect(
        TavernCardCodec.suggestedFileName(card, extension: 'png'),
        '灯塔_看守人_第一季.png',
      );
    });

    test('空名字有兜底', () {
      const card = TavernCard();
      expect(
        TavernCardCodec.suggestedFileName(card, extension: 'json'),
        'tavern_card.json',
      );
    });

    test('过长名字被截断', () {
      final card = TavernCard(name: 'a' * 80);
      final name = TavernCardCodec.suggestedFileName(card, extension: 'json');
      expect(name.length, lessThanOrEqualTo(45));
      expect(name.endsWith('.json'), isTrue);
    });
  });
}
