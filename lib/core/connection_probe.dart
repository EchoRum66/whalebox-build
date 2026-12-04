import 'dart:async';
import 'dart:io';

/// 连接探测结果。
///
/// `ok` 的判定是「服务在」而不是「访问成功」：dsh web 对未登录的请求返回
/// 401，这也说明链路通。把它当失败会让用户反复改一个本来正确的地址。
class ProbeResult {
  const ProbeResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// 探一下这个地址背后有没有在听。
///
/// 只做一次 GET，5 秒连接超时 / 8 秒整体超时。分类给原因，别笼统说「失败」：
///  * 连不上 → 端口没起 / 地址写错 / 忘了 adb reverse
///  * 401/403 → 服务在，要登录
///  * 404 → 连到别的服务了
///  * 5xx → 服务在但自己出错了
Future<ProbeResult> probeConnection(String raw) async {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return const ProbeResult(
      ok: false,
      message: '地址格式不对，需要形如 http://127.0.0.1:3080',
    );
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return const ProbeResult(ok: false, message: '只支持 http / https');
  }

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.getUrl(uri);
    final response = await request.close().timeout(const Duration(seconds: 8));
    await response.drain<void>();
    final code = response.statusCode;
    return switch (code) {
      200 || 204 => ProbeResult(ok: true, message: '连接正常（HTTP $code）'),
      401 || 403 => ProbeResult(
          ok: true,
          message: '服务在，但需要登录（HTTP $code）—— 把带 token 的入口地址填到「登录入口」',
        ),
      404 => const ProbeResult(
          ok: false,
          message: '连到了别的服务（HTTP 404），确认端口是不是 dsh web',
        ),
      _ when code >= 500 => ProbeResult(
          ok: false,
          message: '服务返回 HTTP $code，它自己出错了，看 dsh 的日志',
        ),
      _ => ProbeResult(ok: true, message: '服务有响应（HTTP $code）'),
    };
  } on SocketException catch (error) {
    return ProbeResult(
      ok: false,
      message: '连不上 ${uri.host}:${uri.port}：${error.osError?.message ?? '目标不可达'}\n'
          '先确认 dsh web 已启动；开发机连真机时还需要 adb reverse tcp:${uri.port} tcp:${uri.port}。',
    );
  } on TimeoutException {
    return const ProbeResult(
      ok: false,
      message: '连接超时：8 秒内没有响应。检查地址、端口与网络。',
    );
  } on HandshakeException catch (error) {
    return ProbeResult(ok: false, message: 'TLS 握手失败：${error.message}');
  } catch (error) {
    return ProbeResult(ok: false, message: '连接失败：$error');
  } finally {
    client.close(force: true);
  }
}
