/// 日志脱敏（鲸盒版）。
///
/// dsh-go 的实现会顺带调 secret_mask / ansi 两个模块；鲸盒只需要两个函数：
/// 把远端命令回显里的 token、以及 Authorization 头里的凭据打码。够用就好，
/// 不引更多文件。
library;

const String redactionMark = '***';

final RegExp _launchToken = RegExp(
  r'(?<![A-Za-z0-9_.-])([A-Za-z0-9_.-]*token)=[A-Za-z0-9._~%:+/=-]+',
  caseSensitive: false,
);

final RegExp _bearer = RegExp(
  r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+',
  caseSensitive: false,
);

final RegExp _queryToken = RegExp(
  r'([?&](?:token|key|secret|password)=)[^&\s]+',
  caseSensitive: false,
);

/// 把 `token=…`、`?token=…`、`Authorization: Bearer …` 打码。
String _maskTokens(String text) {
  if (text.isEmpty) return text;
  return text
      .replaceAllMapped(_launchToken, (m) => '${m.group(1)}=$redactionMark')
      .replaceAllMapped(_queryToken, (m) => '${m.group(1)}$redactionMark')
      .replaceAllMapped(_bearer, (m) => '${m.group(1)} $redactionMark');
}

/// 一段诊断文本的通用处理：先脱敏，再截断过长的行。
///
/// [maxLineLength] 与 dsh-go 对齐（2000），避免把一整屏 base64 打进诊断包。
///
/// 注意：这里**不**导出名为 `redactRemoteTokens` 的函数——`remote_shell.dart`
/// 里已有一个同名的（搬来的，供远端命令回显用），两者同时可见会冲突。
String redactDiagnostics(String text, {int maxLineLength = 2000}) {
  final redacted = _maskTokens(text);
  if (redacted.length <= maxLineLength) return redacted;
  final out = StringBuffer();
  var count = 0;
  for (final line in redacted.split('\n')) {
    if (count++ > 0) out.write('\n');
    out.write(line.length <= maxLineLength ? line : '${line.substring(0, maxLineLength)}…');
  }
  return out.toString();
}
