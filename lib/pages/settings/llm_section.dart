import 'package:flutter/material.dart';

import '../../core/secrets.dart';
import '../../theme/whale_theme.dart';
import '../tavern/chat/deepseek_client.dart';

/// 设置里的「模型与密钥」。
///
/// 只做 DeepSeek：模型下拉里只有 deepseek 系列，没有别的 provider 入口。
/// 这里填的是 API Key，存进系统密钥库（不是普通偏好），因为
/// shared_preferences 会进备份、也能被 adb backup 带走。
class LlmSection extends StatefulWidget {
  const LlmSection({super.key});

  @override
  State<LlmSection> createState() => _LlmSectionState();
}

class _LlmSectionState extends State<LlmSection> {
  static const Secrets _secrets = Secrets();

  final TextEditingController _key = TextEditingController();
  final TextEditingController _baseUrl = TextEditingController();

  String _model = DeepSeekClient.availableModels.first;
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;
  bool _obscure = true;
  String? _testResult;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _key.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final key = await _secrets.readDeepSeekKey();
    final baseUrl = await _secrets.readDeepSeekBaseUrl();
    final model = await _secrets.readDeepSeekModel();
    if (!mounted) return;
    setState(() {
      _key.text = key;
      _baseUrl.text = baseUrl;
      _model = DeepSeekClient.availableModels.contains(model)
          ? model
          : DeepSeekClient.availableModels.first;
      _loading = false;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await _secrets.writeDeepSeekKey(_key.text);
    await _secrets.writeDeepSeekBaseUrl(_baseUrl.text);
    await _secrets.writeDeepSeekModel(_model);
    if (!mounted) return;
    setState(() => _saving = false);
    _toast('已保存');
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final client = DeepSeekClient(
      apiKey: _key.text.trim(),
      baseUrl: _baseUrl.text.trim().isEmpty ? 'https://api.deepseek.com' : _baseUrl.text.trim(),
      model: _model,
    );
    final error = await client.verify();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = error == null;
      _testResult = error ?? '密钥可用（HTTP 200）';
    });
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _key,
            obscureText: _obscure,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'DeepSeek API Key',
              hintText: 'sk-…',
              helperText: '存在系统密钥库，不进普通偏好、不进备份',
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  size: 20,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: DropdownButtonFormField<String>(
            initialValue: _model,
            isDense: true,
            decoration: const InputDecoration(labelText: '模型', isDense: true),
            // 只有 deepseek 系列。不做多供应商。
            items: DeepSeekClient.availableModels
                .map((m) => DropdownMenuItem<String>(value: m, child: Text(m)))
                .toList(growable: false),
            onChanged: (value) {
              if (value != null) setState(() => _model = value);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: TextField(
            controller: _baseUrl,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Base URL（一般不用改）',
              hintText: 'https://api.deepseek.com',
            ),
          ),
        ),
        if (_testResult != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Text(
              _testResult!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: _testOk ? WhalePalette.accent : theme.colorScheme.error,
                height: 1.45,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Row(
            children: <Widget>[
              OutlinedButton(
                onPressed: _testing ? null : _test,
                child: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('测试密钥'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '保存中…' : '保存'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
