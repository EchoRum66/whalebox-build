import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/pages/tavern/tavern_models.dart';

void main() {
  group('宽容读取工具', () {
    test('asLooseString 处理各种脏类型', () {
      expect(asLooseString(null), '');
      expect(asLooseString(null, fallback: 'x'), 'x');
      expect(asLooseString('文本'), '文本');
      expect(asLooseString(12), '12');
      expect(asLooseString(true), 'true');
      expect(asLooseString(<Object?>['a', null, 2]), 'a\n2');
      expect(asLooseString(<String, Object?>{'k': 'v'}), '{"k":"v"}');
    });

    test('asLooseStringList 兼容单字符串与混杂数组', () {
      expect(asLooseStringList(null), isEmpty);
      expect(asLooseStringList('  '), isEmpty);
      expect(asLooseStringList('奇幻'), <String>['奇幻']);
      expect(
        asLooseStringList(<Object?>['奇幻', 3, null, ' ']),
        <String>['奇幻', '3'],
      );
      expect(asLooseStringList(<String, Object?>{'a': 1}), isEmpty);
    });

    test('asLooseBool / asLooseDouble / asLooseInt', () {
      expect(asLooseBool(null, fallback: true), isTrue);
      expect(asLooseBool('TRUE'), isTrue);
      expect(asLooseBool('0'), isFalse);
      expect(asLooseBool(0), isFalse);
      expect(asLooseBool('随便'), isFalse);
      expect(asLooseDouble('12.5'), 12.5);
      expect(asLooseDouble(null, fallback: 100), 100);
      expect(asLooseInt('42'), 42);
      expect(asLooseInt('4.9'), 4);
      expect(asLooseInt(null, fallback: 7), 7);
    });
  });

  group('TavernCard.fromAnyJson', () {
    test('平铺 v2 脏卡：字段缺失、类型错都不抛', () {
      final card = TavernCard.fromAnyJson(<String, dynamic>{
        'name': 123,
        'description': <String>[],
        'personality': null,
        'first_mes': 42,
        'tags': '单标签',
        'alternate_greetings': '只有一条',
        'character_book': '这不是一个对象',
        'created_at': 'not-a-number',
      });
      expect(card.name, '123');
      expect(card.description, '');
      expect(card.personality, '');
      expect(card.firstMessage, '42');
      expect(card.tags, <String>['单标签']);
      expect(card.alternateGreetings, <String>['只有一条']);
      expect(card.worldBook, isNull);
      expect(card.createdAt, greaterThan(0));
    });

    test('空 Map 也能构造', () {
      final card = TavernCard.fromAnyJson(<String, dynamic>{});
      expect(card.name, '');
      expect(card.displayName, '未命名角色');
      expect(card.summary, '还没有填写简介');
      expect(card.tags, isEmpty);
    });

    test('v3 包装卡会解开 data', () {
      final card = TavernCard.fromAnyJson(<String, dynamic>{
        'spec': 'chara_card_v3',
        'spec_version': '3.0',
        'data': <String, dynamic>{
          'name': '灯神',
          'first_mes': '你捡起了一盏灯。',
          'tags': <Object?>['奇幻', '许愿'],
          'character_book': <String, dynamic>{
            'name': '灯神的世界',
            'entries': <Object?>[
              <String, dynamic>{
                'keys': '愿望',
                'content': '愿望会造成反噬。',
                'insertion_order': '12.5',
                'enabled': 'false',
              },
            ],
          },
        },
      });
      expect(card.name, '灯神');
      expect(card.firstMessage, '你捡起了一盏灯。');
      expect(card.tags, <String>['奇幻', '许愿']);
      expect(card.worldBook, isNotNull);
      expect(card.worldBook!.name, '灯神的世界');
      expect(card.worldBook!.entries, hasLength(1));
      final entry = card.worldBook!.entries.first;
      expect(entry.keys, <String>['愿望']);
      expect(entry.insertionOrder, 12.5);
      expect(entry.enabled, isFalse);
    });

    test('没有 spec 但带 data 时也接受', () {
      final card = TavernCard.fromAnyJson(<String, dynamic>{
        'data': <String, dynamic>{'name': '无 spec 卡'},
      });
      expect(card.name, '无 spec 卡');
    });

    test('toJson / toFlatJson 往返一致', () {
      final original = TavernCard(
        id: 'abc123',
        name: '灯塔看守人',
        description: '守着一座不灭的灯。',
        firstMessage: '灯还亮着。',
        alternateGreetings: <String>['你又来了。'],
        tags: <String>['悬疑', '海'],
        creator: 'someone',
        characterVersion: '1.2',
        createdAt: 1700000000000,
        updatedAt: 1700000001000,
      );
      final roundTrip = TavernCard.fromAnyJson(original.toJson());
      expect(roundTrip, original);
      expect(roundTrip.hashCode, original.hashCode);

      final flat = TavernCard.fromAnyJson(original.toFlatJson());
      expect(flat.name, original.name);
      expect(flat.id, 'abc123');
      expect(original.toJson()['spec'], 'chara_card_v3');
      expect(original.toFlatJson()['character_book'], isNull);
    });

    test('copyWith 可以显式清空世界书与头像', () {
      final card = TavernCard(
        name: '甲',
        worldBook: const WorldBook(name: '乙'),
        avatarPath: '/tmp/a.png',
      );
      final cleared = card.copyWith(worldBook: null, avatarPath: null);
      expect(cleared.worldBook, isNull);
      expect(cleared.avatarPath, isNull);
      final kept = card.copyWith(name: '丙');
      expect(kept.worldBook, card.worldBook);
      expect(kept.avatarPath, '/tmp/a.png');
    });
  });

  group('WorldBook / WorldEntry', () {
    test('以 id 为键的 entries 也能解析', () {
      final book = WorldBook.fromJson(<String, dynamic>{
        'name': '地图',
        'entries': <String, dynamic>{
          '0': <String, dynamic>{'keys': <Object?>['港口'], 'content': '港口很吵'},
        },
      });
      expect(book.entries, hasLength(1));
      expect(book.entries.first.content, '港口很吵');
    });

    test('完全脏的 entries 直接跳过', () {
      final book = WorldBook.fromJson(<String, dynamic>{
        'entries': <Object?>[null, 'x', 3, <String, dynamic>{}],
      });
      expect(book.entries, hasLength(1));
      expect(book.entries.first.enabled, isTrue);
      expect(book.entries.first.insertionOrder, 100);
    });

    test('相等性与复制', () {
      const entry = WorldEntry(keys: <String>['a'], content: '内容');
      final copy = entry.copyWith(enabled: false);
      expect(copy == entry, isFalse);
      expect(copy.content, '内容');
      final book = WorldBook(name: '书', entries: <WorldEntry>[entry]);
      expect(book.copyWith(name: '书2').name, '书2');
      expect(book, WorldBook(name: '书', entries: <WorldEntry>[entry]));
      expect(book.hashCode, WorldBook(name: '书', entries: <WorldEntry>[entry]).hashCode);
    });

    test('label 有兜底', () {
      expect(const WorldEntry().label, '未命名条目');
      expect(const WorldEntry(keys: <String>['a', 'b']).label, 'a、b');
    });
  });
}
