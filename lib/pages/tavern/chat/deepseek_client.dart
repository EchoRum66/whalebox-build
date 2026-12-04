import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 一条对话消息。
class ChatMessage {
  const ChatMessage({required this.role, required this.content});

  /// `system` / `user` / `assistant`。
  final String role;
  final String content;

  Map<String, dynamic> toJson() => <String, dynamic>{'role': role, 'content': content};
}

/// 流式返回的一块。
///
/// [done] 为 true 时 [text] 一般是空的，只表示流结束。带 [error] 时表示这一轮
/// 以失败收场，调用方要保留草稿并提示。
class ChatChunk {
  const ChatChunk({this.text = '', this.done = false, this.error});

  final String text;
  final bool done;
  final String? error;
}

/// 取消句柄。
///
/// 为什么不用 StreamSubscription.cancel：用户点「停止」时我们要立刻关掉
/// HTTP 连接（否则服务端还在生成、token 还在烧），而 cancel subscription
/// 只是不接了。这个类把两件事一起做。
class ChatCancellation {
  HttpClient? _client;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void _attach(HttpClient client) {
    _client = client;
    if (_cancelled) client.close(force: true);
  }

  /// 取消。幂等。
  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
    _client = null;
  }
}

/// DeepSeek 的聊天客户端。
///
/// 只用 OpenAI 兼容的 `/chat/completions`，SSE 解析 `data:` 行。
/// 不引第三方 SDK：这条链路的全部需求就是「POST 一次、逐块读 SSE」，
/// 引一个包来省这 80 行不划算，而且自己写才能精确控制取消时关连接。
class DeepSeekClient {
  DeepSeekClient({
    required this.apiKey,
    this.baseUrl = 'https://api.deepseek.com',
    this.model = 'deepseek-chat',
  });

  final String apiKey;
  final String baseUrl;

  /// 默认 `deepseek-chat`。只列 deepseek 系列（见 [availableModels]）。
  final String model;

  /// App 里允许选择的模型。只做 DeepSeek。
  static const List<String> availableModels = <String>[
    'deepseek-chat',
    'deepseek-reasoner',
  ];

  /// 流式对话。
  ///
  /// 任何异常都会以 [ChatChunk.error] 的形式从流里出来，而不是让流抛错——
  /// 这样调用方的 `await for` 只需要处理一种情况。
  Stream<ChatChunk> streamChat({
    required List<ChatMessage> messages,
    ChatCancellation? cancellation,
    double temperature = 0.9,
    int maxTokens = 2048,
  }) async* {
    if (apiKey.trim().isEmpty) {
      yield const ChatChunk(error: '还没填 DeepSeek API Key（设置 → 模型与密钥）');
      return;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    cancellation?._attach(client);

    try {
      final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions');
      final request = await client.postUrl(uri);
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.authorizationHeader, 'Bearer $apiKey')
        ..set(HttpHeaders.acceptHeader, 'text/event-stream');
      request.add(utf8.encode(jsonEncode(<String, dynamic>{
        'model': model,
        'messages': messages.map((m) => m.toJson()).toList(growable: false),
        'stream': true,
        'temperature': temperature,
        'max_tokens': maxTokens,
      })));

      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode == 401) {
        yield const ChatChunk(error: 'API Key 无效或已过期（HTTP 401）');
        return;
      }
      if (response.statusCode == 402) {
        yield const ChatChunk(error: '账户余额不足（HTTP 402），去 DeepSeek 平台充值');
        return;
      }
      if (response.statusCode == 429) {
        yield const ChatChunk(error: '被限流了（HTTP 429），等一会儿再试');
        return;
      }
      if (response.statusCode >= 400) {
        final body = await response.transform(utf8.decoder).join();
        yield ChatChunk(error: 'HTTP ${response.statusCode}：${_shorten(body)}');
        return;
      }

      // SSE：一行一个 `data: {...}`，结束时是 `data: [DONE]`。
      final lines = response
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      await for (final line in lines) {
        if (cancellation?.isCancelled ?? false) {
          yield const ChatChunk(done: true);
          return;
        }
        if (line.isEmpty || !line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload == '[DONE]') {
          yield const ChatChunk(done: true);
          return;
        }
        try {
          final decoded = jsonDecode(payload);
          if (decoded is! Map) continue;
          final choices = decoded['choices'];
          if (choices is! List || choices.isEmpty) continue;
          final delta = (choices.first as Map)['delta'];
          if (delta is! Map) continue;
          final content = delta['content'];
          if (content is String && content.isNotEmpty) {
            yield ChatChunk(text: content);
          }
        } catch (_) {
          // 单行解析失败不该中断整轮：跳过继续读。
          continue;
        }
      }
      yield const ChatChunk(done: true);
    } on SocketException catch (error) {
      yield ChatChunk(
        error: '连不上 ${Uri.tryParse(baseUrl)?.host ?? baseUrl}：${error.osError?.message ?? '网络不可达'}',
      );
    } on TimeoutException {
      yield const ChatChunk(error: '请求超时（30s）');
    } on HandshakeException {
      yield const ChatChunk(error: 'TLS 握手失败，检查网络或代理');
    } catch (error) {
      if (cancellation?.isCancelled ?? false) {
        yield const ChatChunk(done: true);
        return;
      }
      yield ChatChunk(error: '$error');
    } finally {
      client.close(force: true);
    }
  }

  /// 验证密钥：发一条最小请求，只关心能不能通。
  Future<String?> verify() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions');
      final request = await client.postUrl(uri);
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      request.add(utf8.encode(jsonEncode(<String, dynamic>{
        'model': model,
        'messages': const <Map<String, String>>[
          <String, String>{'role': 'user', 'content': 'ping'},
        ],
        'max_tokens': 1,
        'stream': false,
      })));
      final response = await request.close().timeout(const Duration(seconds: 20));
      await response.drain<void>();
      return switch (response.statusCode) {
        200 => null,
        401 => 'API Key 无效（HTTP 401）',
        402 => '余额不足（HTTP 402）',
        429 => '被限流（HTTP 429）',
        final code => 'HTTP $code',
      };
    } on SocketException catch (error) {
      return '连不上：${error.osError?.message ?? '网络不可达'}';
    } catch (error) {
      return '$error';
    } finally {
      client.close(force: true);
    }
  }

  /// 查余额（DeepSeek 的 `/user/balance`）。
  ///
  /// 返回值：
  ///  * `ok == true` 时 [text] 是给人看的余额串，例如 `¥12.34`；
  ///  * `ok == false` 时 [text] 是失败原因（Key 无效 / 网络不通 / 余额接口 404）。
  ///
  /// 账号卡和「模型」二级页都用它，所以这里不允许抛异常。
  Future<({bool ok, String text})> balance() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/user/balance');
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      final response = await request.close().timeout(const Duration(seconds: 12));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 401) return (ok: false, text: 'Key 无效');
      if (response.statusCode >= 400) {
        return (ok: false, text: '余额接口 HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) return (ok: false, text: '余额返回格式不认识');
      final infos = decoded['balance_infos'];
      if (infos is List && infos.isNotEmpty) {
        final first = infos.first;
        if (first is Map) {
          final currency = first['currency']?.toString() ?? '';
          final total = first['total_balance']?.toString() ??
              first['granted_balance']?.toString() ??
              '';
          final symbol = switch (currency) {
            'CNY' => '¥',
            'USD' => r'$',
            _ => '',
          };
          final available = decoded['is_available'] == true;
          return (
            ok: true,
            text: '$symbol$total${symbol.isEmpty ? ' $currency' : ''}'
                '${available ? '' : ' · 不可用'}',
          );
        }
      }
      return (ok: false, text: '余额为空');
    } on SocketException {
      return (ok: false, text: '网络不通');
    } on TimeoutException {
      return (ok: false, text: '余额查询超时');
    } catch (error) {
      return (ok: false, text: '余额查询失败');
    } finally {
      client.close(force: true);
    }
  }

  static String _shorten(String text) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length <= 160 ? flat : '${flat.substring(0, 160)}…';
  }
}
