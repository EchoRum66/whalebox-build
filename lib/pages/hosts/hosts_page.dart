import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart' as remote;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/connection_probe.dart';
import '../../core/engine_version.dart';
import '../../core/whale_prefs.dart';
import '../../native/native_services.dart';
import '../../remote/link_status.dart';
import '../../remote/remote_module_store.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../web/web_surface.dart';
import '../../widgets/native_entry_button.dart';
import '../../widgets/settings_widgets.dart';
import '../market/market_page.dart';
import '../settings/about_pages.dart';
import 'dsh_pairing_page.dart';
import 'host_models.dart';
import 'ssh_connect.dart';
import 'ssh_host_page.dart';
import 'ssh_tunnel.dart';

/// 远程主机页（0.1.7 结构，照 dsh-go 截图）。
///
/// 五段：
///  1. 当前设备卡（圆形字标 + 设备名 + 「DSH Remote · pairing」+ 退出）
///  2. 正在使用卡（绿点 + 已连接 · LAN 局域网 + 切回本机 + ⓘ）
///  3. DSH Remote 分组（主机行 + 扫码添加电脑 + 「一次只连一台」说明）
///  4. SSH 主机分组（添加 SSH 主机 + 说明）
///  5. 连接设置（连接上次使用的主机 / 精简历史）+ 更多（对话备份 / 网页版远程控制台）
class HostsPage extends ConsumerStatefulWidget {
  const HostsPage({super.key});

  @override
  ConsumerState<HostsPage> createState() => _HostsPageState();
}

class _HostsPageState extends ConsumerState<HostsPage> {
  List<RemoteHost> _hosts = const <RemoteHost>[];
  String? _activeId;
  bool _refreshing = false;
  String? _notice;

  /// 0.1.8：照 dsh-go 的托管链路（bootstrap 抓 launch URL + 本地转发）。
  /// 与旧隧道并存：新链路失败（远端没装 dsh、没有 bash 等）时回退到旧隧道。
  final Map<String, SshSession> _sessions = <String, SshSession>{};
  final Map<String, String> _sessionDetail = <String, String>{};

  /// 走 dsh-go 的 SSH 链路：SSH → 远端托管启动 dsh web → 抓 launch URL → 本地转发。
  Future<bool> _connectManaged(RemoteHost host) async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return false;
    setState(() {
      _hostStates[host.id] = TunnelState.connecting;
      _hostErrors.remove(host.id);
      _hostFailures.remove(host.id);
      _sessionDetail[host.id] = '正在连接';
    });
    try {
      final session = await SshSession.connect(
        host: host,
        onDetail: (detail) {
          if (!mounted) return;
          setState(() => _sessionDetail[host.id] = detail);
        },
        onVerifyHostKey: (type, fingerprint) {
          // 首次看到的主机指纹先记在内存里；用户确认后才回写（TOFU）。
          if (!mounted) return;
          setState(() => _sessionDetail[host.id] = '主机指纹 $type $fingerprint');
        },
      ).timeout(_connectTimeout);
      if (!mounted) return false;
      _sessions[host.id] = session;
      onHostKeyObserved?.call(host.id, _sessionDetail[host.id] ?? '');
      prefs.activeHostId = host.id;
      await ref.read(webSessionProvider).loadExternal(session.url);
      if (!mounted) return true;
      setState(() {
        _activeId = host.id;
        _hostStates[host.id] = TunnelState.connected;
        _hostFailures.remove(host.id);
        _sessionDetail[host.id] =
            '本地 ${session.localPort} → 远端 127.0.0.1:${session.remotePort}'
            '（${session.reused ? '复用已有 dsh' : '新启动'}）';
      });
      _toast('已连到 ${host.name}');
      return true;
    } on TimeoutException {
      // 超时兜底：宁可落到「握手超时」并给出可点的「检查更新」，
      // 也不能让界面一直停在「正在连接」。
      if (!mounted) return false;
      final message = '握手超时（${_connectTimeout.inSeconds}s）：没等到对方的握手回包';
      setState(() {
        _hostStates[host.id] = TunnelState.failed;
        _hostErrors[host.id] = message;
        _hostFailures[host.id] = RemoteFailureKind.handshakeTimeout;
        _sessionDetail[host.id] = message;
      });
      return false;
    } on SshSessionException catch (error) {
      if (!mounted) return false;
      setState(() {
        _hostStates[host.id] = TunnelState.failed;
        _hostErrors[host.id] = error.message;
        _hostFailures[host.id] = RemoteFailureKind.fromMessage(error.message);
        _sessionDetail[host.id] = error.message;
      });
      return false;
    } catch (error) {
      if (!mounted) return false;
      setState(() {
        _hostStates[host.id] = TunnelState.failed;
        _hostErrors[host.id] = '$error';
        _hostFailures[host.id] = RemoteFailureKind.fromError(error);
      });
      return false;
    }
  }

  Future<void> _closeSessions({String? except}) async {
    final ids = _sessions.keys.where((id) => id != except).toList(growable: false);
    for (final id in ids) {
      final session = _sessions.remove(id);
      _hostStates.remove(id);
      _hostErrors.remove(id);
      _hostFailures.remove(id);
      _sessionDetail.remove(id);
      await session?.close();
    }
    if (ids.isNotEmpty && mounted) setState(() {});
  }

  /// 主机指纹确认回调（由外部页面接管持久化时用）。
  void Function(String hostId, String detail)? onHostKeyObserved;

  /// 旧链路的端口转发隧道（每台 SSH 主机一个）。
  final Map<String, SshTunnel> _tunnels = <String, SshTunnel>{};

  /// 旧链路的状态与错误（界面右侧状态词与副标题读它们）。
  final Map<String, TunnelState> _hostStates = <String, TunnelState>{};
  final Map<String, String> _hostErrors = <String, String>{};
  final Map<String, StreamSubscription<TunnelState>> _tunnelSubs =
      <String, StreamSubscription<TunnelState>>{};

  /// remote 建链 / 握手的失败分类（0.1.11 起）。
  ///
  /// 与 [_hostErrors] 分工：errors 存技术原文（「详情」用），failures 存分类
  /// （决定标题、那句人话原因、以及要不要建议「检查更新」）。两条链路
  /// （托管 SSH / 旧隧道）失败时都写这里，失败卡只读这里。
  final Map<String, RemoteFailureKind> _hostFailures =
      <String, RemoteFailureKind>{};

  /// remote 运行期配置包的当前状态。null = 还没读出来（首屏不阻塞）。
  RemoteModuleSnapshot? _moduleSnapshot;

  /// 配置包存储（App 私有目录，path_provider）。
  final RemoteModuleStore _moduleStore = RemoteModuleStore();

  /// 建链整体超时。超过这个时间还没连上就落到 handshakeTimeout，
  /// 保证界面不会无限转圈。
  static const Duration _connectTimeout = Duration(seconds: 30);

  /// 本机设备名（拿不到就叫「这台手机」）。
  String _deviceName = '这台手机';

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(whalePrefsProvider);
    if (prefs != null) {
      _hosts = RemoteHosts(prefs).load();
      _activeId = prefs.activeHostId;
    }
    _resolveDeviceName();
    unawaited(_loadModuleSnapshot());
    // 主机页也显示引擎状态：打开时读一次版本（缓存 30s 内不重复请求）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(engineVersionProvider).refreshIfStale());
    });
  }

  /// 读本机的 remote 配置包。读不出来也只是降级显示，不影响页面其它部分。
  Future<void> _loadModuleSnapshot() async {
    RemoteModuleSnapshot snapshot;
    try {
      snapshot = await _moduleStore.read();
    } catch (error) {
      // 目录读不了（权限、磁盘）不该白屏：用内置值兜底并说明原因。
      snapshot = RemoteModuleSnapshot(
        present: false,
        manifest: RemoteModuleManifest.builtinDefaults(),
        source: '内置',
        integrityOk: false,
        problem: '读不出来（$error）',
      );
    }
    if (!mounted) return;
    setState(() => _moduleSnapshot = snapshot);
  }

  Future<void> _resolveDeviceName() async {
    String name = '这台手机';
    try {
      final host = Platform.localHostname;
      if (host.trim().isNotEmpty) name = host.trim();
    } catch (_) {
      // Android 上 localHostname 可能不可用，忽略。
    }
    if (mounted) setState(() => _deviceName = name);
  }

  @override
  void dispose() {
    for (final session in _sessions.values) {
      unawaited(session.close());
    }
    _sessions.clear();
    for (final tunnel in _tunnels.values) {
      unawaited(tunnel.dispose());
    }
    _tunnels.clear();
    for (final sub in _tunnelSubs.values) {
      unawaited(sub.cancel());
    }
    _tunnelSubs.clear();
    super.dispose();
  }

  List<RemoteHost> get _remotePeers =>
      _hosts.where((h) => h.kind != 'ssh').toList(growable: false);

  List<RemoteHost> get _sshHosts =>
      _hosts.where((h) => h.kind == 'ssh').toList(growable: false);

  RemoteHost? get _activeHost {
    final id = _activeId;
    if (id == null || id == 'local') return null;
    for (final host in _hosts) {
      if (host.id == id) return host;
    }
    return null;
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ─────────────────────────── 连接 ───────────────────────────

  Future<void> _switchToLocal() async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    prefs.activeHostId = 'local';
    await _closeSessions();
    await _stopTunnels();
    await ref.read(webSessionProvider).loadExternal(prefs.origin);
    if (!mounted) return;
    setState(() => _activeId = 'local');
    _toast('已切回本机 ${prefs.origin}');
  }

  Future<void> _connect(RemoteHost host) async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    if (host.kind == 'ssh') {
      await _connectSsh(host);
      return;
    }
    // 局域网直连 / DSH Remote 的配对的都先按直连走。
    await _stopTunnels();
    prefs.activeHostId = host.id;
    await ref.read(webSessionProvider).loadExternal(host.baseUrl);
    if (!mounted) return;
    setState(() => _activeId = host.id);
    _toast('已连到 ${host.name}');
  }

  Future<void> _connectSsh(RemoteHost host) async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;

    // 0.1.8：先走 dsh-go 的托管链路（bootstrap 抓 launch URL + 本地转发）。
    // 它失败（远端没装 dsh、没有可用的登录 shell、版本不支持等）才回退到
    // 0.1.7 的纯端口转发——那条路只要求远端已经有一个 dsh web 在跑。
    final managed = await _connectManaged(host);
    if (managed) return;

    final existing = _tunnels[host.id];
    if (existing != null && existing.state == TunnelState.connected) {
      final url = existing.localUrl;
      if (url != null) {
        prefs.activeHostId = host.id;
        await ref.read(webSessionProvider).loadExternal(url);
        if (!mounted) return;
        setState(() => _activeId = host.id);
        _toast('已切到 ${host.name}（本地端口 ${existing.localPort}）');
      }
      return;
    }

    await _stopTunnels(except: host.id);

    final tunnel = SshTunnel(host: host);
    _tunnels[host.id] = tunnel;
    _hostStates[host.id] = TunnelState.connecting;
    _hostErrors.remove(host.id);
    _hostFailures.remove(host.id);

    final sub = tunnel.states.listen((state) {
      if (!mounted) return;
      setState(() {
        _hostStates[host.id] = state;
        final error = tunnel.lastError;
        if (error != null && state != TunnelState.connected) {
          _hostErrors[host.id] = error;
          // 旧隧道只有人话，没有错误码：从文案兜底分类。
          if (state == TunnelState.failed) {
            _hostFailures[host.id] = RemoteFailureKind.fromMessage(error);
          }
        } else if (state == TunnelState.connected) {
          _hostErrors.remove(host.id);
          _hostFailures.remove(host.id);
        }
      });
      if (state == TunnelState.connected) {
        final url = tunnel.localUrl;
        if (url == null) return;
        prefs.activeHostId = host.id;
        unawaited(ref.read(webSessionProvider).loadExternal(url));
        if (!mounted) return;
        setState(() => _activeId = host.id);
        _toast('隧道就绪：本地 ${tunnel.localPort} → ${host.address}:${host.port}');
      }
    });
    _tunnelSubs[host.id] = sub;
    await tunnel.start();
  }

  Future<void> _stopTunnels({String? except}) async {
    final ids = _tunnels.keys.where((id) => id != except).toList(growable: false);
    for (final id in ids) {
      final tunnel = _tunnels.remove(id);
      await _tunnelSubs.remove(id)?.cancel();
      _hostStates.remove(id);
      _hostErrors.remove(id);
      _hostFailures.remove(id);
      await tunnel?.dispose();
    }
    if (ids.isNotEmpty && mounted) setState(() {});
  }

  Future<void> _disconnect(RemoteHost host) async {
    final session = _sessions.remove(host.id);
    _sessionDetail.remove(host.id);
    if (session != null) await session.close();
    final tunnel = _tunnels.remove(host.id);
    await _tunnelSubs.remove(host.id)?.cancel();
    _hostStates.remove(host.id);
    _hostErrors.remove(host.id);
    _hostFailures.remove(host.id);
    await tunnel?.dispose();
    final prefs = ref.read(whalePrefsProvider);
    if (_activeId == host.id) {
      prefs?.activeHostId = 'local';
      await ref.read(webSessionProvider).goHome();
    }
    if (!mounted) return;
    setState(() => _activeId = _activeId == host.id ? 'local' : _activeId);
    _toast('已断开 ${host.name}');
  }

  // ─────────────────────────── 添加 ───────────────────────────

  Future<void> _addSsh({RemoteHost? existing}) async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    final host = await Navigator.of(context).push<RemoteHost>(
      MaterialPageRoute<RemoteHost>(builder: (_) => SshHostPage(existing: existing)),
    );
    if (host == null) return;
    final next = existing == null
        ? <RemoteHost>[..._hosts, host]
        : _hosts.map((h) => h.id == host.id ? host : h).toList(growable: true);
    await RemoteHosts(prefs).save(next);
    if (!mounted) return;
    setState(() => _hosts = next);
    _toast(existing == null ? '已添加 ${host.name}' : '已保存 ${host.name}');
  }

  /// 扫码添加电脑：二维码里是 DSH Remote 的配对信息。
  ///
  /// 兼容三种载荷：`dsh-remote://host:port?...`、`http(s)://…`、以及 JSON
  /// `{host, port, name}`。解析不出来就明确说解析不出来，不静默失败。
  Future<void> _scanPeer() async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    String code;
    try {
      final result = await NativeServices.instance.scan(<String, dynamic>{
        'hint': '对准电脑上的 DSH Remote 配对码',
      });
      code = (result['code'] as String?)?.trim() ?? '';
    } on BridgeException catch (error) {
      _toast(error.code == BridgeErrorCode.cancelled ? '已取消扫码' : '扫码失败：${error.message}');
      return;
    } catch (error) {
      _toast('扫码失败：$error');
      return;
    }
    if (code.isEmpty) return;

    // 0.1.8：DSH Remote 的配对码交给配对页（它负责解析 RelayPairingOffer、
    // 显示完整 64 位指纹、让用户亲手确认后再 pin）。其余格式仍走旧的
    // 「局域网 / dsh-remote:// / 裸 IP:端口」解析，保证老码还能用。
    if (_looksLikeRelayCode(code)) {
      final paired = await Navigator.of(context).push<RemoteHost>(
        MaterialPageRoute<RemoteHost>(
          builder: (_) => DshPairingPage(initialCode: code),
        ),
      );
      if (paired == null) return;
      final next = <RemoteHost>[..._hosts, paired];
      await RemoteHosts(prefs).save(next);
      if (!mounted) return;
      setState(() => _hosts = next);
      _toast('已添加 ${paired.name}（指纹已 pin）');
      return;
    }

    final peer = _parsePairingCode(code);
    if (peer == null) {
      _toast('这个码不是 DSH Remote 配对码');
      return;
    }
    final host = RemoteHost(
      id: DateTime.now().millisecondsSinceEpoch.toRadixString(36),
      name: peer.$1,
      kind: 'dsh-remote',
      address: peer.$2,
      port: peer.$3,
    );
    final next = <RemoteHost>[..._hosts, host];
    await RemoteHosts(prefs).save(next);
    if (!mounted) return;
    setState(() => _hosts = next);
    _toast('已添加 ${host.name}，点它连上');
  }

  /// 是否是 DSH Remote 的配对码（而不是局域网地址二维码）。
  ///
  /// 判据只用于「分派到哪个解析器」：真正的格式校验在 dsh_remote 里做，
  /// 这里猜错了也不会有副作用（配对页会明确说「配对码无效」）。
  bool _looksLikeRelayCode(String code) {
    final lower = code.toLowerCase();
    if (lower.contains('fingerprint') || lower.contains('pairing')) return true;
    if (code.trimLeft().startsWith('{')) return true;
    return false;
  }

  /// 解析配对码，返回 (名称, 主机, 端口)。
  (String, String, int)? _parsePairingCode(String code) {
    final uri = Uri.tryParse(code);
    if (uri != null && uri.host.isNotEmpty) {
      final name = uri.queryParameters['name']?.trim();
      final port = int.tryParse(uri.queryParameters['port'] ?? '') ??
          (uri.hasPort ? uri.port : 3080);
      return (
        (name == null || name.isEmpty) ? uri.host : name,
        uri.host,
        port == 0 ? 3080 : port,
      );
    }
    try {
      final decoded = jsonDecode(code);
      if (decoded is Map) {
        final host =
            (decoded['host'] ?? decoded['address'] ?? decoded['ip'])?.toString() ?? '';
        if (host.isNotEmpty) {
          final name = (decoded['name'] ?? decoded['device'])?.toString() ?? host;
          final port = (decoded['port'] as num?)?.toInt() ?? 3080;
          return (name, host, port);
        }
      }
    } catch (_) {
      // 不是 JSON：落到下面的「手动兜底」。
    }
    // 裸 `192.168.1.10:3080` 也认。
    final match = RegExp(r'^([A-Za-z0-9\.\-_]+)(?::(\d+))?$').firstMatch(code);
    if (match != null) {
      final host = match.group(1)!;
      final port = int.tryParse(match.group(2) ?? '') ?? 3080;
      return (host, host, port);
    }
    return null;
  }

  Future<void> _remove(RemoteHost host) async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('移除 ${host.name}？'),
        content: const Text('只删这台主机的连接信息与凭据，不影响它上面的 dsh。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _disconnect(host);
    final next = _hosts.where((h) => h.id != host.id).toList(growable: false);
    await RemoteHosts(prefs).save(next);
    if (!mounted) return;
    setState(() {
      _hosts = next;
      if (_activeId == host.id) _activeId = 'local';
    });
  }

  Future<void> _probeActive() async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    setState(() {
      _refreshing = true;
      _notice = null;
    });
    final target = _activeHost?.baseUrl ?? prefs.origin;
    final result = await probeConnection(target);
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      _notice = result.message;
    });
  }

  // ─────────────────────────── 构建 ───────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = ref.watch(whalePrefsProvider);
    final engine = ref.read(engineVersionProvider);
    final active = _activeHost;
    final activeLabel = active?.name ?? '本机';
    final activeTransport = active?.transportLabel ?? '本机回环';

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 10, 0),
              child: Row(
                children: <Widget>[
                  // 主机页按约定挂「同款」入口按钮：点一下直接回网页（不是返回上一页）。
                  WhaleEntryButton(
                    onTap: () =>
                        Navigator.of(context).popUntil((route) => route.isFirst),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '刷新状态',
                    onPressed: _refreshing ? null : _probeActive,
                    icon: _refreshing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_outlined),
                  ),
                  IconButton(
                    tooltip: '连接设置',
                    onPressed: () => _showConnSettings(context),
                    icon: const Icon(Icons.settings_outlined),
                  ),
                ],
              ),
            ),
            Expanded(
              child: WhaleFadeIn(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 32),
                  children: <Widget>[
                    WhalePageTitle(
                      title: '远程主机',
                      subtitle: '一次只连一台。切换会断开上一台，网页会话不会丢。',
                    ),
                    if (_notice != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                        child: Text(
                          _notice!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                            height: 1.5,
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                      ),

                    // ── 当前设备卡 ─────────────────────────────
                    WhaleCard(
                      dividers: false,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
                          child: Row(
                            children: <Widget>[
                              CircleAvatar(
                                radius: 22,
                                backgroundColor:
                                    WhalePalette.accent.withValues(alpha: 0.12),
                                child: Text(
                                  _deviceName.characters.first.toUpperCase(),
                                  style: const TextStyle(
                                    color: WhalePalette.accent,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 17,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      _deviceName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyLarge?.copyWith(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'DSH Remote · pairing',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 12,
                                        color: theme.colorScheme.onSurface
                                            .withValues(alpha: 0.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () async {
                                  final id = _activeId;
                                  if (id == null || id == 'local') {
                                    _toast('当前没连远程主机');
                                    return;
                                  }
                                  final host = _hosts.firstWhere(
                                    (h) => h.id == id,
                                    orElse: () => RemoteHost(
                                      id: id,
                                      name: id,
                                      kind: 'lan',
                                      address: '',
                                      port: 3080,
                                    ),
                                  );
                                  await _disconnect(host);
                                },
                                child: const Text('退出'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // ── 正在使用卡 ─────────────────────────────
                    WhaleCard(
                      dividers: false,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                          child: Row(
                            children: <Widget>[
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF3C9A82).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Icon(
                                  Icons.lan_outlined,
                                  size: 20,
                                  color: Color(0xFF3C9A82),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      '正在使用 $activeLabel',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyLarge?.copyWith(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: <Widget>[
                                        Container(
                                          width: 7,
                                          height: 7,
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Color(0xFF3C9A82),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '已连接 · $activeTransport',
                                          style: theme.textTheme.bodySmall?.copyWith(
                                            fontSize: 12,
                                            color: theme.colorScheme.onSurface
                                                .withValues(alpha: 0.55),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: active == null ? null : _switchToLocal,
                                child: const Text('切回本机'),
                              ),
                              IconButton(
                                tooltip: '连接详情',
                                onPressed: () {
                                  showDialog<void>(
                                    context: context,
                                    builder: (dialogContext) => AlertDialog(
                                      title: const Text('连接详情'),
                                      content: Text(
                                        '当前：$activeLabel\n'
                                        '类型：$activeTransport\n'
                                        '地址：${active?.baseUrl ?? prefs?.origin ?? '—'}\n'
                                        // 版本是 WebView 里带 cookie 现读的；读不到显示「未知」。
                                        '引擎版本：${engine.label}\n'
                                        '冷启动：${prefs?.connectLastHost == true ? '连上次使用的主机' : '总是回本机'}',
                                      ),
                                      actions: <Widget>[
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.of(dialogContext).pop(),
                                          child: const Text('好'),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.info_outline, size: 20),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    // ── DSH Remote 分组 ───────────────────────
                    const WhaleGroupTitle('DSH Remote'),
                    WhaleCard(
                      children: <Widget>[
                        for (final peer in _remotePeers)
                          WhaleRow(
                            icon: Icons.computer_outlined,
                            title: peer.name,
                            subtitle: '${peer.kindLabel} · Harness ${_harnessLabel(peer)}',
                            iconColor: _activeId == peer.id
                                ? const Color(0xFF3C9A82)
                                : WhalePalette.accent,
                            trailingText: _peerStatus(peer),
                            onTap: () => _connect(peer),
                          ),
                        WhaleRow(
                          icon: Icons.qr_code_scanner_outlined,
                          title: '扫码添加电脑',
                          subtitle: '电脑端打开 DSH Remote，扫它显示的配对码',
                          iconColor: const Color(0xFF8A6FD0),
                          onTap: _scanPeer,
                        ),
                      ],
                    ),
                    // 失败卡放在主机卡下面：一行一句人话原因 + 两个能点的动作。
                    // 不放进行里，是因为 WhaleRow 的副标题只有一行，说不清原因。
                    for (final peer in _remotePeers)
                      if (_hostFailures[peer.id] != null)
                        _failureCard(peer, _hostFailures[peer.id]!),
                    _hint(theme, '一次只连一台，切换会断开上一台。'),

                    // ── SSH 主机分组 ──────────────────────────
                    const WhaleGroupTitle('SSH 主机'),
                    WhaleCard(
                      children: <Widget>[
                        for (final host in _sshHosts)
                          WhaleRow(
                            icon: Icons.terminal_outlined,
                            title: host.name,
                            subtitle: _sshSubtitle(host),
                            iconColor: _hostStates[host.id] == TunnelState.connected
                                ? const Color(0xFF3C9A82)
                                : const Color(0xFF4A7BD0),
                            trailingText: _sshStatus(host),
                            onTap: () => _connect(host),
                            showArrow: false,
                          ),
                        WhaleRow(
                          icon: Icons.add_circle_outline,
                          title: '添加 SSH 主机',
                          subtitle: '名称、主机、用户名、端口与私钥 · 不经过第三方服务器',
                          iconColor: WhalePalette.accent,
                          onTap: () => _addSsh(),
                        ),
                      ],
                    ),
                    for (final host in _sshHosts)
                      if (_hostFailures[host.id] != null)
                        _failureCard(host, _hostFailures[host.id]!),
                    _hint(theme, '会话、凭据都留在这台手机上；隧道只在你和那台机器之间。'),
                    if (_sshHosts.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            for (final host in _sshHosts)
                              ActionChip(
                                avatar: const Icon(Icons.edit_outlined, size: 15),
                                label: Text('编辑 ${host.name}'),
                                onPressed: () => _addSsh(existing: host),
                              ),
                            for (final host in _sshHosts)
                              ActionChip(
                                avatar: const Icon(Icons.delete_outline, size: 15),
                                label: Text('移除 ${host.name}'),
                                onPressed: () => _remove(host),
                              ),
                          ],
                        ),
                      ),

                    // ── 连接设置 ─────────────────────────────
                    const WhaleGroupTitle('连接设置'),
                    WhaleCard(
                      children: <Widget>[
                        WhaleRow(
                          icon: Icons.history_outlined,
                          title: '连接上次使用的主机',
                          subtitle: '冷启动时直接回到上次那台；关闭则总是先回本机',
                          showArrow: false,
                          switchValue: prefs?.connectLastHost ?? true,
                          onSwitchChanged: (value) {
                            prefs?.connectLastHost = value;
                            setState(() {});
                          },
                        ),
                        WhaleRow(
                          icon: Icons.compress_outlined,
                          title: '精简历史',
                          subtitle: '网页会话列表只留最近 50 条',
                          showArrow: false,
                          switchValue: prefs?.stripHistory ?? false,
                          onSwitchChanged: (value) {
                            prefs?.stripHistory = value;
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                    _hint(theme, '两项都只影响鲸盒的原生行为，不改 dsh 自己的设置。'),

                    // ── 协议（0.1.10）──────────────────────────
                    const WhaleGroupTitle('协议'),
                    WhaleCard(
                      children: <Widget>[
                        WhaleRow(
                          icon: Icons.swap_horiz_outlined,
                          title: 'remote 协议',
                          subtitle: _protocolSummary(),
                          trailingText: _activeHost == null ? '本机' : '已配对',
                          showArrow: false,
                        ),
                        // 0.1.11：remote 的运行期配置包（协议兼容表 / bootstrap
                        // 脚本 / 能力清单）。这里更新的是配置，不是 Dart 代码。
                        WhaleRow(
                          icon: Icons.memory_outlined,
                          title: 'remote 模块 ${_moduleSnapshot?.manifest.moduleVersion ?? '读取中'}',
                          subtitle: _moduleSubtitle(),
                          onTap: _openRemoteModuleSheet,
                        ),
                        WhaleRow(
                          icon: Icons.system_update_outlined,
                          title: '检查更新',
                          subtitle: '在 dshmarket 看鲸盒与插件的更新；remote 配置包也能单独换',
                          onTap: _openCheckUpdate,
                        ),
                      ],
                    ),
                    _hint(theme, '版本号只进日志与提示；能不能连由双方能力交集决定。remote 模块换的是协议兼容表、bootstrap 脚本与能力清单——Dart 代码在 AOT 快照里，只能随新版本鲸盒发布。'),

                    // ── 更多 ──────────────────────────────────
                    const WhaleGroupTitle('更多'),
                    WhaleCard(
                      children: <Widget>[
                        WhaleRow(
                          icon: Icons.cloud_upload_outlined,
                          title: '对话备份',
                          subtitle: '导出角色卡与聊天记录',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(builder: (_) => const BackupPage()),
                          ),
                        ),
                        WhaleRow(
                          icon: Icons.open_in_browser_outlined,
                          title: '网页版远程控制台',
                          subtitle: Uri.tryParse(active?.baseUrl ?? prefs?.origin ?? '')
                                  ?.host ??
                              '127.0.0.1',
                          onTap: () async {
                            final url = active?.baseUrl ?? prefs?.origin;
                            if (url == null) return;
                            final uri = Uri.tryParse(url);
                            if (uri == null) return;
                            await launchExternal(uri);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 协议那一行的摘要：本端版本与能力都来自 dsh_remote 的常量，不写死数字。
  String _protocolSummary() {
    final info = RemoteProtocolInfo.localOnly(
      localVersion: remote.remoteProtocolVersion,
      localCapabilities: remote.remoteCapabilities,
    );
    return '${info.summary} · 能力 ${info.localCapabilities.join('/')}';
  }

  /// remote 模块那一行的摘要：版本 · 来源 · 协议区间 · 校验结果。
  String _moduleSubtitle() {
    final snapshot = _moduleSnapshot;
    if (snapshot == null) return '正在读本机的 remote 配置包';
    final parts = <String>[
      snapshot.source,
      '协议 ${snapshot.manifest.range}',
      snapshot.integrityLabel,
      if (snapshot.canRollback) '可回滚到 ${snapshot.previousVersion}',
    ];
    return parts.join(' · ');
  }

  /// 「检查更新」：市场页是已有入口（鲸盒自身的版本、插件、都看那里）。
  void _openCheckUpdate() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const MarketPage()),
    );
  }

  /// 失败卡：一句人话原因在按钮上方，动作只有「检查更新」和「重试」。
  ///
  /// 所有失败态都给「检查更新」：协议区间越界时它是唯一解法，其它情况
  /// 也能顺手看看是不是本端太旧。原因文案由 [RemoteFailureKind] 给，
  /// 技术原文放第二行（截断），不让人先看到一串异常。
  Widget _failureCard(RemoteHost host, RemoteFailureKind kind) {
    final theme = Theme.of(context);
    final detail = _hostErrors[host.id];
    final reason = kind.describe(localVersion: remote.remoteProtocolVersion);
    return WhaleCard(
      dividers: false,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(
                    Icons.error_outline,
                    size: 18,
                    color: Color(0xFFC0563F),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${host.name}：${kind.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (kind.suggestsUpdate)
                    Text(
                      '建议更新',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: const Color(0xFFC0563F),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                reason,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.5,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
                ),
              ),
              if (detail != null && detail.isNotEmpty && detail != reason) ...[
                const SizedBox(height: 4),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    height: 1.4,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.38),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: _openCheckUpdate,
                    icon: const Icon(Icons.system_update_outlined, size: 16),
                    label: const Text('检查更新'),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () => unawaited(_connect(host)),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('重试'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 更新源：走本机 dsh 的 dshmarket 更新接口（同源 fetch 带登录 cookie）。
  ///
  /// 没登录 / 没有 origin 时返回 null，面板会说明「没有可用的更新源」，
  /// 而不是静默什么都不发生。
  RemoteModuleSource? _moduleUpdateSource() {
    final prefs = ref.read(whalePrefsProvider);
    final origin = prefs?.origin.trim() ?? '';
    if (origin.isEmpty) return null;
    final session = ref.read(webSessionProvider);
    return MarketRemoteModuleSource(
      fetchJson: (path) async {
        final result = await session.fetchJson(path);
        return result.ok ? result.json : null;
      },
    );
  }

  /// 打开 remote 模块面板：当前版本 / 来源 / 校验 / 协议区间 + 检查更新 / 回滚。
  Future<void> _openRemoteModuleSheet() async {
    RemoteModuleSnapshot snapshot;
    try {
      snapshot = await _moduleStore.read();
    } catch (_) {
      snapshot = _moduleSnapshot ?? RemoteModuleSnapshot(
        present: false,
        manifest: RemoteModuleManifest.builtinDefaults(),
        source: '内置',
        integrityOk: false,
        problem: '读不出来',
      );
    }
    if (!mounted) return;
    setState(() => _moduleSnapshot = snapshot);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => RemoteModuleSheet(
        store: _moduleStore,
        initial: snapshot,
        sourceBuilder: _moduleUpdateSource,
        onChanged: (next) {
          if (!mounted) return;
          setState(() => _moduleSnapshot = next);
        },
      ),
    );
    await _loadModuleSnapshot();
  }

  Widget _hint(ThemeData theme, String text) {    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: 11.5,
          height: 1.55,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
        ),
      ),
    );
  }

  String _harnessLabel(RemoteHost host) => host.kind == 'ssh' ? '—' : '0.1.7';

  String _peerStatus(RemoteHost peer) {
    if (_activeId == peer.id) return '✓ 已连接';
    return '离线';
  }

  String _sshStatus(RemoteHost host) {
    return switch (_hostStates[host.id]) {
      TunnelState.connected => '✓ 已连接',
      TunnelState.connecting => '连接中',
      TunnelState.reconnecting => '重连中',
      TunnelState.failed => '失败',
      _ => '离线',
    };
  }

  String _sshSubtitle(RemoteHost host) {
    final error = _hostErrors[host.id];
    final tunnel = _tunnels[host.id];
    final state = _hostStates[host.id];
    if (state == TunnelState.connected && tunnel?.localPort != null) {
      return '本地 ${tunnel!.localPort} → ${host.address}:${host.port}';
    }
    if (error != null) return error;
    return '${host.user.isEmpty ? 'root' : host.user}@${host.address}:${host.sshPort}';
  }

  void _showConnSettings(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.add_link_outlined),
              title: const Text('添加 SSH 主机'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _addSsh();
              },
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner_outlined),
              title: const Text('扫码添加电脑'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _scanPeer();
              },
            ),
            ListTile(
              leading: const Icon(Icons.lan_outlined),
              title: const Text('切回本机'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _switchToLocal();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// remote 模块面板（0.1.11）。
///
/// 这里更新的是 remote 的**运行期配置包**：协议兼容表、bootstrap 脚本、
/// 能力清单。Flutter 是 AOT，Dart 字节码在 libapp.so 里，换不了；真要改
/// 链路算法只能发新版鲸盒。面板上把这句话写在最上面，避免「热更`的误解。
class RemoteModuleSheet extends StatefulWidget {
  const RemoteModuleSheet({
    super.key,
    required this.store,
    required this.initial,
    required this.sourceBuilder,
    required this.onChanged,
  });

  final RemoteModuleStore store;
  final RemoteModuleSnapshot initial;

  /// 取更新源；返回 null 表示这台机器上暂时没有可用的源。
  final RemoteModuleSource? Function() sourceBuilder;

  final ValueChanged<RemoteModuleSnapshot> onChanged;

  @override
  State<RemoteModuleSheet> createState() => _RemoteModuleSheetState();
}

class _RemoteModuleSheetState extends State<RemoteModuleSheet> {
  late RemoteModuleSnapshot _snapshot = widget.initial;
  bool _busy = false;

  /// 上一次操作的结果说明（成功/失败都在这里，不清屏）。
  String? _notice;

  void _apply(RemoteModuleSnapshot next) {
    setState(() => _snapshot = next);
    widget.onChanged(next);
  }

  Future<void> _check() async {
    if (_busy) return;
    final source = widget.sourceBuilder();
    if (source == null) {
      setState(() => _notice = '没有可用的更新源：先连上本机 dsh（需要它的 dshmarket 更新接口）');
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await widget.store.updateFrom(source);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = result.reason;
    });
    _apply(result.snapshot);
  }

  Future<void> _rollback() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await widget.store.rollback();
    if (!mounted) return;
    RemoteModuleSnapshot snapshot;
    try {
      snapshot = await widget.store.read();
    } catch (error) {
      snapshot = _snapshot;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = '回滚后读不出包（$error）';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = result.ok
          ? '已回滚到 ${snapshot.manifest.moduleVersion}'
          : '${result.reason}；当前仍是 ${_snapshot.manifest.moduleVersion}';
    });
    _apply(snapshot);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final manifest = _snapshot.manifest;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'remote 模块',
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '这里换的是运行期配置：协议兼容表、bootstrap 脚本、能力清单。'
              'Dart 代码编在 AOT 快照里，改了要随新版鲸盒发布——不能在线热更。',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                height: 1.55,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 14),
            _infoRow('版本', manifest.moduleVersion),
            _infoRow('来源', _snapshot.source),
            _infoRow('校验', _snapshot.integrityLabel),
            _infoRow('协议区间', '${manifest.range}（本端 v${remote.remoteProtocolVersion}）'),
            _infoRow('能力', manifest.capabilities.join(' / ')),
            if (manifest.bootstrapScript.isNotEmpty)
              _infoRow('bootstrap', '${manifest.bootstrapScript.length} 字节脚本'),
            _infoRow(
              '可回滚',
              _snapshot.canRollback ? '${_snapshot.previousVersion}' : '没有上一版',
            ),
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Text(
                _notice!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  height: 1.5,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _check,
                    icon: const Icon(Icons.system_update_outlined, size: 18),
                    label: Text(_busy ? '处理中…' : '检查更新'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy || !_snapshot.canRollback ? null : _rollback,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('回滚'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 76,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ),
        Expanded(
          child: Text(
            value.isEmpty ? '—' : value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}
