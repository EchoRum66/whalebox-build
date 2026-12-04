import 'package:flutter/material.dart';

/// 鲸盒的原生入口按钮（**同款**于网页里被接管的那一个）。
///
/// 形态约定（0.1.7）：
///  * 44×44、圆角 14、淡底、三条杠（1.8px 描边、端点圆）——与注入脚本换上去
///    的 `#wbx-menu-icon` 同一套画法，视觉上像同一个按钮换了宿主；
///  * **只出现在左上角**：酒馆页、主机页用它回网页；网页页由注入脚本接管，
///    原生不画（只有 JS 认不出结构时才在顶栏原位出兜底热区）；
///  * 设置、插件市场及子页**不挂**，用普通返回；
///  * 不做左下角悬浮按钮。
class WhaleEntryButton extends StatelessWidget {
  const WhaleEntryButton({
    super.key,
    required this.onTap,
    this.tooltip = '回到网页',
  });

  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Tooltip(
          message: tooltip,
          child: Material(
            color: scheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: scheme.onSurface.withValues(alpha: 0.08),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: CustomPaint(
                painter: _ThreeBarsPainter(
                  color: scheme.onSurface.withValues(alpha: 0.75),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 三条杠。与网页里那段 SVG 同一规格：viewBox 24、线宽 1.8、圆端点。
class _ThreeBarsPainter extends CustomPainter {
  const _ThreeBarsPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    // 44 的容器里画 22 宽的图形，居中。
    final left = (size.width - 22) / 2;
    final right = left + 22;
    final top = (size.height - 12) / 2;
    for (var i = 0; i < 3; i++) {
      final y = top + 6 * i;
      canvas.drawLine(Offset(left, y), Offset(right, y), paint);
    }
  }

  @override
  bool shouldRepaint(_ThreeBarsPainter oldDelegate) => oldDelegate.color != color;
}
