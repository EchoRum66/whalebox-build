import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../theme/whale_theme.dart';
import '../../web/native_bridge.dart';

/// 关于页：版本、签名指纹、原生桥方法。
///
/// 证书指纹是升级的锚点 —— 它是公开信息（任何人都能从装好的包里读到），
/// 放在这里是为了出问题时能当场比对，不用再去翻文档。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  /// 正式证书的 SHA-256（2026-12-03 建立）。
  ///
  /// 每次都一样：改了签名密钥，老用户就装不上新版本，只能卸载重装、数据全丢。
  static const String certSha256 =
      'DC:90:EC:19:38:AC:F2:50:17:6A:20:61:37:F3:99:53:18:'
      'BB:42:13:BA:8B:7F:E2:14:0B:13:BA:17:CB:D7:C2';

  /// 证书主体（DN）。
  static const String certDn =
      'CN=WhaleBox, OU=Dev, O=EchoRum66, L=Local, ST=Local, C=CN';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final version = ref.watch(bootVersionProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          const SizedBox(height: 8),
          Center(
            child: Column(
              children: <Widget>[
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[WhalePalette.brand, WhalePalette.accent],
                    ),
                  ),
                  child: const Icon(Icons.water_outlined, color: Colors.white, size: 38),
                ),
                const SizedBox(height: 12),
                Text(
                  '鲸盒 WhaleBox',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                ),
                Text(
                  'v$version · io.github.echorum66.whalebox',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          _Section(
            title: '签名证书',
            children: <Widget>[
              _Row(label: '主体', value: certDn, mono: true),
              const SizedBox(height: 8),
              _Row(label: 'SHA-256', value: certSha256, mono: true),
              const SizedBox(height: 6),
              Text(
                '这个指纹必须始终不变，否则已安装的用户无法覆盖升级。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),

          _Section(
            title: '原生桥',
            children: <Widget>[
              Text(
                '网页通过 window.WhaleNative 调用，白名单之外一律拒绝。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final entry in _bridgeMethods.entries)
                    _MethodChip(method: entry.key, note: entry.value),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '失败码：${NativeBridge.failureCodes.join(' / ')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),

          _Section(
            title: '它不是什么',
            children: <Widget>[
              Text(
                '鲸盒不是 dsh 的替代品，也不改网页内容。它以浏览器身份打开 dsh web，'
                '只补它拿不到的东西：相机、扫码、通知、分享、文件、剪贴板，'
                '以及一个原生的侧边栏。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.6,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 白名单方法 → 一句话说明。
  static const Map<String, String> _bridgeMethods = <String, String>{
    'camera': '拍照 / 选图，可 attach 直接进附件',
    'scan': '扫码',
    'notify': '本地通知',
    'share': '系统分享',
    'clipboard': '读写剪贴板',
    'pickFile': '选文件（base64 回传）',
    'saveFile': '保存文件',
  };
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                letterSpacing: 0.6,
              ),
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: mono ? 'monospace' : null,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

class _MethodChip extends StatelessWidget {
  const _MethodChip({required this.method, required this.note});

  final String method;
  final String note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: note,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          method,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
