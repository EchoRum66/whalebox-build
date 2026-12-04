import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/remote/remote_module_store.dart';

/// remote 模块配置包的 stage → activate → rollback 三态自检。
///
/// 全程用临时目录当 App 私有目录，不需要远端主机、不需要 path_provider 插件。
void main() {
  late Directory appSupport;
  late RemoteModuleStore store;

  setUp(() async {
    appSupport = await Directory.systemTemp.createTemp('whalebox_remote_module_');
    store = RemoteModuleStore(appSupportDirectory: () async => appSupport);
  });

  tearDown(() async {
    if (await appSupport.exists()) {
      try {
        await appSupport.delete(recursive: true);
      } catch (_) {
        // Windows 上偶尔还有句柄没释放，留着不影响其它用例。
      }
    }
  });

  /// 造一份合法的配置包字节。
  Uint8List pack({
    String version = '1.1.0',
    int protocolMin = 1,
    int protocolMax = 2,
    List<String> capabilities = const <String>['noise-ik', 'pairing-v2'],
    String bootstrapScript = 'dsh web --port 3080',
  }) =>
      RemoteModuleManifest(
        moduleVersion: version,
        protocolMin: protocolMin,
        protocolMax: protocolMax,
        capabilities: capabilities,
        bootstrapScript: bootstrapScript,
      ).encode();

  Future<void> install(Uint8List bytes, {String source = '测试源'}) async {
    final staged = await store.stage(
      bytes,
      expectedSha256: sha256Hex(bytes),
      source: source,
    );
    expect(staged.ok, isTrue, reason: staged.reason);
    final activated = await store.activate();
    expect(activated.ok, isTrue, reason: activated.reason);
  }

  test('没有任何包时 read() 用内置默认值，不抛', () async {
    final snapshot = await store.read();
    expect(snapshot.present, isFalse);
    expect(snapshot.source, '内置');
    expect(snapshot.manifest.moduleVersion, 'builtin');
    expect(snapshot.integrityOk, isTrue);
    expect(snapshot.canRollback, isFalse);
    expect(snapshot.rowLabel, 'builtin · 内置');
  });

  test('stage → activate：包生效，第一次没有 previous', () async {
    final bytes = pack();
    final staged = await store.stage(
      bytes,
      expectedSha256: sha256Hex(bytes),
      source: 'dshmarket',
    );
    expect(staged.ok, isTrue, reason: staged.reason);
    expect(staged.manifest?.moduleVersion, '1.1.0');

    final activated = await store.activate();
    expect(activated.ok, isTrue, reason: activated.reason);

    final snapshot = await store.read();
    expect(snapshot.present, isTrue);
    expect(snapshot.manifest.moduleVersion, '1.1.0');
    expect(snapshot.source, 'dshmarket');
    expect(snapshot.integrityOk, isTrue, reason: snapshot.problem);
    expect(snapshot.manifest.supportsPeer(1), isTrue);
    expect(snapshot.manifest.supportsPeer(3), isFalse);
    expect(snapshot.canRollback, isFalse);

    // 目录结构：current 有包，previous 不存在，staging 已清空。
    expect(await Directory('${(await store.root()).path}${Platform.pathSeparator}current').exists(), isTrue);
    expect(await Directory('${(await store.root()).path}${Platform.pathSeparator}previous').exists(), isFalse);
    expect(await store.hasStaged(), isFalse);
  });

  test('二次 activate 把旧版本推进 previous', () async {
    await install(pack(version: '1.1.0'), source: 'dshmarket');
    await install(pack(version: '1.2.0'), source: 'GitHub');

    final snapshot = await store.read();
    expect(snapshot.manifest.moduleVersion, '1.2.0');
    expect(snapshot.source, 'GitHub');
    expect(snapshot.previousVersion, '1.1.0');
    expect(snapshot.canRollback, isTrue);
  });

  test('摘要不符：stage 失败，旧包与目录都不变', () async {
    await install(pack(version: '1.1.0'));
    final before = await store.read();

    final bytes = pack(version: '1.2.0');
    final staged = await store.stage(
      bytes,
      expectedSha256: sha256Hex(utf8.encode('another file')),
      source: 'dshmarket',
    );
    expect(staged.ok, isFalse);
    expect(staged.reason, contains('摘要不符'));
    expect(await store.hasStaged(), isFalse, reason: '失败的包不能留在 staging');

    final after = await store.read();
    expect(after.manifest.moduleVersion, before.manifest.moduleVersion);
    expect(after.present, isTrue);
  });

  test('摘要格式不合法直接拒绝', () async {
    final bytes = pack();
    final staged = await store.stage(bytes, expectedSha256: 'not-a-sha256');
    expect(staged.ok, isFalse);
    expect(staged.reason, contains('sha256'));
  });

  test('manifest 字段不合法（协议区间反了）拒绝入 staging', () async {
    final bytes = pack(version: '9.9.9', protocolMin: 3, protocolMax: 1);
    final staged = await store.stage(bytes, expectedSha256: sha256Hex(bytes));
    expect(staged.ok, isFalse);
    expect(staged.reason, contains('manifest.json'));
    expect(await store.hasStaged(), isFalse);
  });

  test('rollback 回到上一版，且能再切回来', () async {
    await install(pack(version: '1.1.0'), source: 'dshmarket');
    await install(pack(version: '1.2.0'), source: 'GitHub');

    final rolled = await store.rollback();
    expect(rolled.ok, isTrue, reason: rolled.reason);

    final afterRollback = await store.read();
    expect(afterRollback.manifest.moduleVersion, '1.1.0');
    expect(afterRollback.previousVersion, '1.2.0');

    // 再回滚一次 = 又回到 1.2.0（current 与 previous 互换）。
    final again = await store.rollback();
    expect(again.ok, isTrue, reason: again.reason);
    expect((await store.read()).manifest.moduleVersion, '1.2.0');
  });

  test('没有 previous 时 rollback 明确失败，当前包不变', () async {
    await install(pack(version: '1.1.0'));
    final result = await store.rollback();
    expect(result.ok, isFalse);
    expect(result.reason, contains('没有可回滚'));
    expect((await store.read()).manifest.moduleVersion, '1.1.0');
  });

  test('激活失败会回滚到原版本，且不留半份目录', () async {
    await install(pack(version: '1.1.0'));

    var armed = true;
    final faulty = RemoteModuleStore(
      appSupportDirectory: () async => appSupport,
      debugBeforeSwap: () {
        // 模拟「staging → current」这一步炸掉（磁盘满 / 目录被占用）。
        if (armed) throw const FileSystemException('swap failed');
      },
    );
    final bytes = pack(version: '1.2.0');
    final staged = await faulty.stage(
      bytes,
      expectedSha256: sha256Hex(bytes),
      source: 'dshmarket',
    );
    expect(staged.ok, isTrue, reason: staged.reason);

    final activated = await faulty.activate();
    expect(activated.ok, isFalse);
    expect(activated.reason, contains('已回滚'));

    final snapshot = await faulty.read();
    expect(snapshot.manifest.moduleVersion, '1.1.0', reason: '旧包必须还在');
    expect(snapshot.integrityOk, isTrue, reason: snapshot.problem);

    final root = await faulty.root();
    expect(
      await Directory('${root.path}${Platform.pathSeparator}staging').exists(),
      isFalse,
      reason: '失败的 staging 目录必须删掉',
    );
    armed = false;
    expect(await faulty.hasStaged(), isFalse);
  });

  test('updateFrom：成功换上，失败保留旧包并给出原因', () async {
    await install(pack(version: '1.1.0'), source: 'dshmarket');

    // 成功：1.2.0。
    final good = pack(version: '1.2.0');
    final okResult = await store.updateFrom(
      StaticRemoteModuleSource(
        RemoteModuleBundle(bytes: good, sha256: sha256Hex(good), source: 'GitHub'),
        label: 'GitHub',
      ),
    );
    expect(okResult.ok, isTrue, reason: okResult.reason);
    expect(okResult.snapshot.manifest.moduleVersion, '1.2.0');
    expect(okResult.snapshot.previousVersion, '1.1.0');

    // 失败：摘要故意给错。
    final bad = pack(version: '1.3.0');
    final failed = await store.updateFrom(
      StaticRemoteModuleSource(
        RemoteModuleBundle(
          bytes: bad,
          sha256: sha256Hex(utf8.encode('something else')),
          source: 'dshmarket',
        ),
      ),
    );
    expect(failed.ok, isFalse);
    expect(failed.reason, contains('已保留 1.2.0'));
    expect(failed.snapshot.manifest.moduleVersion, '1.2.0');
  });

  test('updateFrom：更新源抛错时保留旧包', () async {
    await install(pack(version: '1.1.0'));
    final result = await store.updateFrom(_ThrowingSource());
    expect(result.ok, isFalse);
    expect(result.reason, contains('断网'));
    expect(result.snapshot.manifest.moduleVersion, '1.1.0');
  });

  test('没有更新时（源返回 null）算成功，不换包', () async {
    await install(pack(version: '1.1.0'));
    final result = await store.updateFrom(StaticRemoteModuleSource(null));
    expect(result.ok, isTrue);
    expect(result.reason, contains('已经是最新'));
    expect(result.snapshot.manifest.moduleVersion, '1.1.0');
  });

  test('包被手改后 read() 报校验异常，但仍能读出内容', () async {
    await install(pack(version: '1.1.0'));
    final root = await store.root();
    final manifestFile = File(
      '${root.path}${Platform.pathSeparator}current${Platform.pathSeparator}manifest.json',
    );
    final tampered = jsonEncode(<String, Object?>{
      ...jsonDecode(await manifestFile.readAsString()) as Map<String, Object?>,
      'moduleVersion': '6.6.6',
    });
    await manifestFile.writeAsString(tampered);

    final snapshot = await store.read();
    expect(snapshot.present, isTrue);
    expect(snapshot.manifest.moduleVersion, '6.6.6');
    expect(snapshot.integrityOk, isFalse);
    expect(snapshot.problem, contains('摘要不符'));
  });

  test('manifest URL 源：内联 manifest + sha256 校验', () async {
    final inline = pack(version: '2.0.0');
    final manifestJson = jsonDecode(utf8.decode(inline)) as Map<String, Object?>;
    final envelope = jsonEncode(<String, Object?>{
      'schema': remoteModuleManifestSchema,
      'moduleVersion': '2.0.0',
      'manifest': manifestJson,
    });
    final source = ManifestUrlRemoteModuleSource(
      manifestUrl: Uri.parse('https://example.invalid/remote-module.json'),
      label: 'GitHub',
      fetchBytes: (uri) async => Uint8List.fromList(utf8.encode(envelope)),
    );
    final bundle = await source.fetch();
    expect(bundle, isNotNull);
    expect(bundle!.sha256, sha256Hex(bundle.bytes));
    expect(RemoteModuleManifest.decode(bundle.bytes)?.moduleVersion, '2.0.0');
  });

  test('manifest URL 源：schema 太新拒收；没给 sha256 的 url 也拒收', () async {
    final envelope = jsonEncode(<String, Object?>{
      'schema': 99,
      'manifest': {'moduleVersion': '9.0.0', 'protocolMin': 1, 'protocolMax': 1, 'capabilities': ['noise-ik']},
    });
    final tooNew = ManifestUrlRemoteModuleSource(
      manifestUrl: Uri.parse('https://example.invalid/a.json'),
      fetchBytes: (uri) async => Uint8List.fromList(utf8.encode(envelope)),
    );
    await expectLater(
      tooNew.fetch(),
      throwsA(isA<RemoteModuleSourceException>().having((e) => e.message, 'message', contains('schema'))),
    );

    final noSha = ManifestUrlRemoteModuleSource(
      manifestUrl: Uri.parse('https://example.invalid/b.json'),
      fetchBytes: (uri) async => Uint8List.fromList(
        utf8.encode(jsonEncode(<String, Object?>{'url': 'https://example.invalid/pack.json'})),
      ),
    );
    await expectLater(
      noSha.fetch(),
      throwsA(isA<RemoteModuleSourceException>().having((e) => e.message, 'message', contains('sha256'))),
    );
  });

  test('归一化摘要：认 sha256: 前缀、大小写与 sha256sum 行', () {
    final hex = sha256Hex(utf8.encode('whalebox'));
    expect(normalizeSha256('sha256:$hex'), hex);
    expect(normalizeSha256(hex.toUpperCase()), hex);
    expect(normalizeSha256('$hex  manifest.json'), hex);
    expect(normalizeSha256('1234'), isNull);
    expect(normalizeSha256(null), isNull);
  });
}

/// 一个总是失败的更新源：模拟断网。
class _ThrowingSource implements RemoteModuleSource {
  @override
  String get label => '断网测试';

  @override
  Future<RemoteModuleBundle?> fetch({String? currentVersion}) async {
    throw const RemoteModuleSourceException('断网了，取不到包');
  }
}
