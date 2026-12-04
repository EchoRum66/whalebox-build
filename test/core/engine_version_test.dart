import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/core/engine_version.dart';

/// 只测解析这一层：`/api/version` 的响应形态在不同实现里不一样，
/// 这里钉死兼容顺序，避免以后有人「顺手」只认一种。
void main() {
  group('parseEngineVersion', () {
    test('顶层 version 优先', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'version': '0.3.1',
          'engineVersion': '0.3.0',
        }),
        '0.3.1',
      );
    });

    test('顶层 engineVersion 兜底', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'engineVersion': '0.3.1-rc.2',
        }),
        '0.3.1-rc.2',
      );
    });

    test('data.version', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'ok': true,
          'data': <String, dynamic>{'version': '0.2.9'},
        }),
        '0.2.9',
      );
    });

    test('data.engine.version', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'data': <String, dynamic>{
            'engine': <String, dynamic>{'version': '1.0.0'},
          },
        }),
        '1.0.0',
      );
    });

    test('数字也算版本', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'version': 4,
        }),
        '4',
      );
    });

    test('空对象 / 空白字符串 / 非字符串 → null', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{}),
        isNull,
      );
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'version': '   ',
        }),
        isNull,
      );
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'version': <String, dynamic>{'value': '0.1.0'},
        }),
        isNull,
      );
    });

    test('版本字符串两端去空白', () {
      expect(
        EngineVersionController.parseEngineVersion(<String, dynamic>{
          'version': '  0.3.1 ',
        }),
        '0.3.1',
      );
    });
  });

  test('读不到时界面文案是「未知」', () {
    expect(kUnknownEngineVersion, '未知');
  });
}
