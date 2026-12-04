/// 网页里主框架导航的策略（照 dsh-go 的 `web_navigation.dart`）。
///
/// 三条结论，顺序就是判定顺序：
///  1. 同源（协议 + 主机 + 端口都一致）→ 留在 WebView 里；
///  2. 别的 http/https 或 `mailto:` → 交给系统浏览器 / 邮件客户端；
///  3. 其余一切 scheme（`intent:`、`alipays:`、`javascript:` …）→ **拦掉**。
///     第 3 条是 dsh-go 有而鲸盒 0.1.7 漏掉的：以前只判断「非本地 http 就外跳」，
///     于是 `intent://` 之类的自定义 scheme 会被塞给 startActivity，页面还留在原地。
enum DshWebNavigation { stay, external, block }

DshWebNavigation dshWebNavigation(Uri base, String url, bool isMainFrame) {
  if (!isMainFrame) return DshWebNavigation.stay;
  final target = Uri.tryParse(url);
  if (target == null) return DshWebNavigation.block;
  final web = target.scheme == 'http' || target.scheme == 'https';
  if (web && target.host.isNotEmpty) {
    if (target.scheme == base.scheme &&
        target.host == base.host &&
        target.port == base.port) {
      return DshWebNavigation.stay;
    }
    return DshWebNavigation.external;
  }
  return target.scheme == 'mailto'
      ? DshWebNavigation.external
      : DshWebNavigation.block;
}
