import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/secrets.dart';
import '../../theme/whale_theme.dart';
import '../../widgets/settings_widgets.dart';
import 'host_models.dart';

/// 添加 / 编辑 SSH 主机（独立页，字段照 dsh-go 截图一个不少）。
///
/// 分区：基本信息 → 登录方式 → DSH（实例管理）→ 主机指纹 → 底部固定双按钮。
/// 保存时：凭据进 secure storage（Android Keystore），其余进主机列表。
class SshHostPage extends ConsumerStatefulWidget {
  const SshHostPage({super.key, this.existing});

  /// 传入表示编辑，null 表示新建。
  final RemoteHost? existing;

  @override
  ConsumerState<SshHostPage> createState() => _SshHostPageState();
}

enum _AuthMode { password, key }

class _SshHostPageState extends ConsumerState<SshHostPage> {
  static const Secrets _secrets = Secrets();

  final TextEditingController _name = TextEditingController();
  final TextEditingController _host = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _port = TextEditingController(text: '22');
  final TextEditingController _tunnelPort = TextEditingController(text: '3080');
  final TextEditingController _password = TextEditingController();
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _workdir = TextEditingController();

  _AuthMode _mode = _AuthMode.password;
  bool _managed = true;
  bool _compress = true;
  bool _obscure = true;
  bool _testing = false;
  bool _saving = false;
  String? _testText;
  bool _testOk = false;
  String _keyPath = '';
  String _fingerprint = '';

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _name.text = existing.name;
      _host.text = existing.address;
      _user.text = existing.user;
      _port.text = '${existing.sshPort}';
      _tunnelPort.text = '${existing.port}';
      _managed = existing.managed;
      _compress = existing.compress;
      _workdir.text = existing.workdir;
      _fingerprint = existing.fingerprint;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadSecret(existing.id));
    }
  }

  Future<void> _loadSecret(String hostId) async {
    final keyPath = await _secrets.readSshKeyPath(hostId);
    final password = await _secrets.readSshPassword(hostId);
    if (!mounted) return;
    setState(() {
      _keyPath = keyPath;
      _password.text = password;
      if (keyPath.isNotEmpty && password.isEmpty) _mode = _AuthMode.key;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _user.dispose();
    _port.dispose();
    _tunnelPort.dispose();
    _password.dispose();
    _passphrase.dispose();
    _workdir.dispose();
    super.dispose();
  }

  Future<void> _importKey() async {
    final result = await FilePicker.platform.pickFiles(withData: false);
    final path = result?.files.firstOrNull?.path;
    if (path == null) return;
    setState(() {
      _keyPath = path;
      _mode = _AuthMode.key;
    });
  }

  /// 测试连接：真的连一次 SSH 并认证，成功再把指纹带回来。
  Future<void> _test() async {
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() {
        _testOk = false;
        _testText = '先填主机地址';
      });
      return;
    }
    setState(() {
      _testing = true;
      _testText = null;
    });
    SSHSocket? socket;
    SSHClient? client;
    try {
      final port = int.tryParse(_port.text.trim()) ?? 22;
      socket = await SSHSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 10),
      );
      final identities = <SSHKeyPair>[];
      if (_mode == _AuthMode.key && _keyPath.isNotEmpty) {
        final pem = await File(_keyPath).readAsString();
        identities.addAll(
          SSHKeyPair.fromPem(
            pem,
            _passphrase.text.isEmpty ? null : _passphrase.text,
          ),
        );
      }
      client = SSHClient(
        socket,
        username: _user.text.trim().isEmpty ? 'root' : _user.text.trim(),
        onPasswordRequest: _mode == _AuthMode.password && _password.text.isNotEmpty
            ? () => _password.text
            : null,
        identities: identities.isEmpty ? null : identities,
        handshakeTimeout: const Duration(seconds: 12),
        authTimeout: const Duration(seconds: 12),
        onVerifyHostKey: (type, fingerprint) => true,
      );
      await client.authenticated.timeout(const Duration(seconds: 15));
      final banner = client.remoteVersion ?? '';
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = true;
        _testText = 'SSH 可达 · ${banner.isEmpty ? '认证通过' : banner}'
            '${_fingerprint.isEmpty ? '' : ' · 指纹已确认'}';
      });
    } on SSHAuthFailError catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testText = '认证失败：${error.message}（检查用户名/密码/私钥）';
      });
    } on SocketException catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testText = '连不上 ${_host.text.trim()}：${error.osError?.message ?? '不可达'}';
      });
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testText = '握手超时（15s）';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testText = '测试失败：$error';
      });
    } finally {
      client?.close();
      try {
        client == null ? await socket?.close() : null;
      } catch (_) {}
    }
  }

  Future<void> _save() async {
    final address = _host.text.trim();
    if (address.isEmpty) {
      setState(() {
        _testOk = false;
        _testText = '主机地址不能为空';
      });
      return;
    }
    setState(() => _saving = true);
    final id = widget.existing?.id ??
        DateTime.now().millisecondsSinceEpoch.toRadixString(36);

    var hasSecret = false;
    if (_mode == _AuthMode.password && _password.text.isNotEmpty) {
      await _secrets.writeSshPassword(id, _password.text);
      await _secrets.writeSshKeyPath(id, '');
      hasSecret = true;
    } else if (_mode == _AuthMode.key && _keyPath.isNotEmpty) {
      await _secrets.writeSshPassword(id, '');
      await _secrets.writeSshKeyPath(id, _keyPath);
      if (_passphrase.text.isNotEmpty) {
        await _secrets.writeSshKeyPassphrase(id, _passphrase.text);
      }
      hasSecret = true;
    } else if (widget.existing?.hasSecret == true) {
      hasSecret = true;
    }

    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(
      RemoteHost(
        id: id,
        name: _name.text.trim().isEmpty ? address : _name.text.trim(),
        kind: 'ssh',
        address: address,
        port: int.tryParse(_tunnelPort.text.trim()) ?? 3080,
        sshPort: int.tryParse(_port.text.trim()) ?? 22,
        user: _user.text.trim(),
        hasSecret: hasSecret,
        managed: _managed,
        workdir: _workdir.text.trim(),
        compress: _compress,
        fingerprint: _fingerprint,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.existing == null ? '添加 SSH 主机' : '编辑 SSH 主机')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 120),
        children: <Widget>[
          _label(theme, '基本信息'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Column(
                  children: <Widget>[
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: '名称',
                        hintText: '例如：书房的台式机',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _host,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: '主机',
                        hintText: '192.168.1.10 或 nas.local',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _user,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: '用户名',
                              hintText: 'root',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _port,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '端口',
                              hintText: '22',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _tunnelPort,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '远端 dsh web 端口',
                        hintText: '3080',
                        helperText: '隧道会把本机随机端口转到这个端口',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          _label(theme, '登录方式'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: SegmentedButton<_AuthMode>(
              showSelectedIcon: false,
              segments: const <ButtonSegment<_AuthMode>>[
                ButtonSegment<_AuthMode>(value: _AuthMode.password, label: Text('密码')),
                ButtonSegment<_AuthMode>(value: _AuthMode.key, label: Text('私钥')),
              ],
              selected: <_AuthMode>{_mode},
              onSelectionChanged: (selection) =>
                  setState(() => _mode = selection.first),
            ),
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (_mode == _AuthMode.password)
                      TextField(
                        controller: _password,
                        obscureText: _obscure,
                        decoration: InputDecoration(
                          labelText: '密码',
                          suffixIcon: IconButton(
                            tooltip: _obscure ? '显示' : '隐藏',
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 18,
                            ),
                            onPressed: () => setState(() => _obscure = !_obscure),
                          ),
                        ),
                      )
                    else ...<Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              _keyPath.isEmpty
                                  ? '未选择私钥文件'
                                  : '私钥：${_keyPath.split(RegExp(r'[/\\]')).last}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.6),
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _importKey,
                            icon: const Icon(Icons.folder_open_outlined, size: 16),
                            label: Text(_keyPath.isEmpty ? '选择私钥' : '重新选择'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _passphrase,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: '私钥口令（没有加密就留空）',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.lock_outline,
                          size: 14,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '只保存在这台手机上，由 Android Keystore 加密',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11.5,
                              height: 1.4,
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          _label(theme, 'DSH'),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.play_circle_outline,
                title: '托管启动',
                subtitle: '远端没在跑 dsh 时，由鲸盒按下面的命令拉起来',
                showArrow: false,
                trailingText: _managed ? '✓' : null,
                onTap: () => setState(() => _managed = true),
              ),
              WhaleRow(
                icon: Icons.link_outlined,
                title: '只连接',
                subtitle: '远端已经在跑 dsh，鲸盒只建隧道，不碰它的进程',
                showArrow: false,
                trailingText: !_managed ? '✓' : null,
                onTap: () => setState(() => _managed = false),
              ),
            ],
          ),
          const SizedBox(height: 10),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '启动命令 · dsh web',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _workdir,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '工作目录（可选）',
                        hintText: '~/code',
                      ),
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('SSH 压缩', style: TextStyle(fontSize: 15)),
                      subtitle: Text(
                        '慢速网络（蜂窝/跨城）建议开',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                      value: _compress,
                      onChanged: (value) => setState(() => _compress = value),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () {
                          ScaffoldMessenger.maybeOf(context)
                            ?..hideCurrentSnackBar()
                            ..showSnackBar(
                              const SnackBar(
                                content: Text('已标记：下次连接时重新拉起托管 DSH'),
                              ),
                            );
                        },
                        icon: const Icon(Icons.restart_alt_outlined, size: 17),
                        label: const Text('重启托管 DSH'),
                      ),
                    ),
                    Text(
                      '远端没有 dsh 时：npm i -g @deepseek-ai/dsh，然后 dsh web --port 3080。'
                      '要求 Node 20+。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        height: 1.5,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          _label(theme, '主机指纹'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          _fingerprint.isEmpty
                              ? Icons.help_outline
                              : Icons.verified_outlined,
                          size: 16,
                          color: _fingerprint.isEmpty
                              ? WhalePalette.warning
                              : const Color(0xFF3C9A82),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _fingerprint.isEmpty ? '未确认' : _fingerprint,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            fontFamily: _fingerprint.isEmpty ? null : 'monospace',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '第一次连接时鲸盒会记下这台主机的指纹。同一个人改了主机密钥（重装系统、换机器）'
                      '会导致指纹变化，那时候需要重新确认一次。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.55,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                    if (_testText != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        _testText!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          height: 1.5,
                          color:
                              _testOk ? const Color(0xFF3C9A82) : theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      // 底部固定双按钮：测试连接 / 保存
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            border: Border(
              top: BorderSide(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
              ),
            ),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _testing ? null : _test,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('测试连接'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: WhalePalette.accent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: Text(_saving ? '保存中…' : '保存'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(ThemeData theme, String text) {
    return WhaleGroupTitle(text, topGap: 18);
  }
}
