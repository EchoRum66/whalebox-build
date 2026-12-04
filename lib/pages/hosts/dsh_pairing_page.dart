import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../native/native_services.dart';
import '../../remote/relay/relay_backend.dart';
import '../../remote/relay_service.dart';
import '../../theme/whale_theme.dart';
import '../../widgets/settings_widgets.dart';
import 'host_models.dart';

/// DSH Remote 配对（照 dsh-go 的 pairing_page 流程，界面用鲸盒自己的）。
///
/// 三步，顺序不能变：
///  1. 解析配对码（`RelayPairingOffer`：server / hostName / hostPlatform /
///     fingerprint / token），指纹是 lowercaseHex(SHA256(key)) 的 64 位；
///  2. **用户亲手核对完整指纹**——这是信任的锚点，不能折叠成「前 8 位」，
///     也不能替用户勾选。确认后才 pin；
///  3. claim 配对，把电脑上显示的 8 位验证码抄回去，等 Host 侧确认。
///
/// 指纹变了一律 fail closed（由 dsh_remote 在 pin 校验时抛出），要恢复只能
/// forgetHost 之后重新配对——这里不提供「忽略一次」的开关。
class DshPairingPage extends ConsumerStatefulWidget {
  const DshPairingPage({super.key, this.initialCode});

  /// 扫码拿到的原始串（为空时让用户粘贴）。
  final String? initialCode;

  @override
  ConsumerState<DshPairingPage> createState() => _DshPairingPageState();
}

class _DshPairingPageState extends ConsumerState<DshPairingPage> {
  final TextEditingController _code = TextEditingController();

  RelayPairingOffer? _offer;
  RelayPairingSession? _session;
  String? _error;
  String? _status;
  bool _busy = false;
  bool _fingerprintConfirmed = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialCode != null && widget.initialCode!.trim().isNotEmpty) {
      _code.text = widget.initialCode!.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
    }
  }

  @override
  void dispose() {
    _session?.cancel();
    _code.dispose();
    super.dispose();
  }

  RelayPairingBackend? get _backend => ref.read(relayPairingProvider);

  Future<void> _scan() async {
    try {
      final result = await NativeServices.instance.scan(<String, dynamic>{
        'hint': '对准电脑上的 DSH Remote 配对码',
      });
      final code = (result['code'] as String?)?.trim() ?? '';
      if (code.isEmpty) return;
      setState(() => _code.text = code);
      await _resolve();
    } on BridgeException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.code == BridgeErrorCode.cancelled ? null : error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  Future<void> _resolve() async {
    final backend = _backend;
    final raw = _code.text.trim();
    if (backend == null) {
      setState(() => _error = '这台设备没有可用的 DSH Remote 后端');
      return;
    }
    if (raw.isEmpty) {
      setState(() => _error = '先扫码或粘贴配对码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = '正在解析配对码';
    });
    try {
      final offer = await backend.resolvePairing(raw);
      if (!mounted) return;
      setState(() {
        _offer = offer;
        _busy = false;
        _status = null;
        _fingerprintConfirmed = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = null;
        _error = _pairingMessage(error);
      });
    }
  }

  Future<void> _claim() async {
    final offer = _offer;
    final backend = _backend;
    if (offer == null || backend == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = '正在提交配对';
    });
    try {
      final session = await backend.claimPairing(offer);
      if (!mounted) return;
      setState(() {
        _session = session;
        _busy = false;
        _status = '在电脑上输入这 8 位验证码';
      });
      final host = await session.completed.timeout(const Duration(seconds: 120));
      if (!mounted) return;
      final remoteHost = RemoteHost(
        id: 'relay-${host.id}',
        name: host.name,
        kind: 'dsh-remote',
        // 配对成功后的直连优先用 DNS 名；relay 由 dsh_remote 自己按路由挑。
        address: offer.server.replaceFirst(RegExp(r'^https?://'), ''),
        port: 443,
        fingerprint: offer.fingerprint,
      );
      Navigator.of(context).pop(remoteHost);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已配对 ${host.name}，指纹已 pin')));
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '等待电脑确认超时（120s）。重新扫码；码过期就再生成一次。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _pairingMessage(error);
      });
    }
  }

  String _pairingMessage(Object error) {
    final text = error.toString();
    if (text.contains('PAIRING_SCAN_INVALID')) return '配对码无效';
    if (text.contains('PAIRING_SERVER_MISMATCH')) return '配对码来自另一个服务器';
    if (text.contains('PAIRING_REQUIRED')) return '这台主机不支持扫码配对';
    if (text.contains('PAIRING_CLOSED')) return '配对码已过期';
    if (text.contains('PAIRING_IDENTITY')) return '设备身份校验失败';
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('DSH Remote 配对')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '配对电脑',
            subtitle: '扫电脑上 DSH Remote 显示的码，核对指纹，再输 8 位验证码。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      controller: _code,
                      minLines: 2,
                      maxLines: 4,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '配对码',
                        hintText: '扫码或粘贴',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _scan,
                          icon: const Icon(Icons.qr_code_scanner_outlined, size: 18),
                          label: const Text('扫码'),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: _busy ? null : _resolve,
                            child: _busy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Text('解析'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                _status!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.5,
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          if (_offer != null) ...<Widget>[
            const WhaleGroupTitle('这台电脑'),
            WhaleCard(
              children: <Widget>[
                WhaleRow(
                  icon: Icons.computer_outlined,
                  title: _offer!.hostName,
                  subtitle: _offer!.hostPlatform,
                  showArrow: false,
                ),
                WhaleRow(
                  icon: Icons.cloud_outlined,
                  title: '服务器',
                  subtitle: _offer!.server,
                  showArrow: false,
                ),
              ],
            ),
            const WhaleGroupTitle('主机指纹（必须与电脑上完全一致）'),
            WhaleCard(
              dividers: false,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // 完整 64 位：每 8 位一组，但整体可一次性复制核对。
                      SelectableText(
                        _formatFingerprint(_offer!.fingerprint),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                          height: 1.7,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${_offer!.fingerprint.length} 位 · lowercaseHex(SHA256)',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11.5,
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.45),
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: _offer!.fingerprint),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.maybeOf(context)
                                ?..hideCurrentSnackBar()
                                ..showSnackBar(
                                  const SnackBar(content: Text('指纹已复制')),
                                );
                            },
                            icon: const Icon(Icons.copy_outlined, size: 15),
                            label: const Text('复制'),
                          ),
                        ],
                      ),
                      const Divider(height: 22),
                      CheckboxListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: _fingerprintConfirmed,
                        onChanged: (value) =>
                            setState(() => _fingerprintConfirmed = value ?? false),
                        title: const Text(
                          '我已核对电脑上显示的指纹，与上面完全一致',
                          style: TextStyle(fontSize: 14),
                        ),
                        subtitle: Text(
                          '确认后会 pin 这把指纹。以后它变了，鲸盒会直接拒绝连接，'
                          '只有忘记这台主机才能重新配对。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            height: 1.5,
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                        controlAffinity: ListTileControlAffinity.leading,
                      ),
                      const SizedBox(height: 10),
                      WhalePrimaryButton(
                        label: _session == null ? '确认并配对' : '等待电脑确认…',
                        enabled: _fingerprintConfirmed && !_busy,
                        onPressed: _session == null ? _claim : () {},
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          if (_session != null) ...<Widget>[
            const WhaleGroupTitle('在电脑上输入'),
            WhaleCard(
              dividers: false,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                  child: Column(
                    children: <Widget>[
                      Text(
                        _session!.code,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 34,
                          letterSpacing: 10,
                          fontWeight: FontWeight.w600,
                          color: WhalePalette.accent,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '有效期到 ${_session!.codeExpiresAt.toLocal().toString().substring(11, 19)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 64 位每 8 位一组，读起来不容易看串行。
  String _formatFingerprint(String raw) {
    final buffer = StringBuffer();
    for (var i = 0; i < raw.length; i += 8) {
      if (i > 0) buffer.write(' ');
      buffer.write(raw.substring(i, i + 8 > raw.length ? raw.length : i + 8));
    }
    return buffer.toString();
  }
}
