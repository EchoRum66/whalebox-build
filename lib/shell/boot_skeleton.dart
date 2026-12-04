import 'dart:async';

import 'package:flutter/material.dart';

import '../core/boot_clock.dart';
import '../theme/whale_theme.dart';

/// 冷启动骨架屏。
///
/// 设计目标是「用户点开就能开始打字」：骨架里的输入框是真的 TextField，
/// 一有焦点就能输入。提交时机由 [onSubmit] 决定——网页还没准备好时，
/// 上层会把文字暂存，等 WebView 首帧后再送进去。
///
/// 视觉上不是一堆灰块：一条呼吸般的品牌条 + 三条错落的消息占位 + 吸底输入区。
class BootSkeleton extends StatefulWidget {
  const BootSkeleton({
    super.key,
    required this.onSubmit,
    this.connectionHint,
  });

  /// 用户按下发送。返回 true 表示已被上层接住。
  final Future<bool> Function(String text) onSubmit;

  /// 顶部的小字提示（例如「正在连接本地服务…」）。null 时不显示。
  final String? connectionHint;

  @override
  State<BootSkeleton> createState() => _BootSkeletonState();
}

class _BootSkeletonState extends State<BootSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    // 输入框就绪即打点：「点图标 → 可输入」的终点。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      markBoot('input-ready');
    });
  }

  @override
  void dispose() {
    _breath.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final accepted = await widget.onSubmit(text);
      if (accepted && mounted) _input.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bubble = isDark ? WhalePalette.darkSurfaceAlt : WhalePalette.lightSurfaceAlt;

    return Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Column(
          children: <Widget>[
            _TopBar(hint: widget.connectionHint, breath: _breath),
            Expanded(
              child: ListView(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                children: <Widget>[
                  _Bubble(breath: _breath, color: bubble, widthFactor: 0.72, alignEnd: false),
                  const SizedBox(height: 14),
                  _Bubble(breath: _breath, color: bubble, widthFactor: 0.86, alignEnd: true),
                  const SizedBox(height: 14),
                  _Bubble(breath: _breath, color: bubble, widthFactor: 0.54, alignEnd: false),
                ],
              ),
            ),
            _Composer(
              controller: _input,
              focusNode: _focus,
              sending: _sending,
              onSend: _submit,
              accent: scheme.primary,
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.hint, required this.breath});

  final String? hint;
  final Animation<double> breath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
      child: Row(
        children: <Widget>[
          AnimatedBuilder(
            animation: breath,
            builder: (context, _) {
              final value = 0.5 + breath.value * 0.5;
              return Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  gradient: LinearGradient(
                    colors: <Color>[
                      WhalePalette.brand.withValues(alpha: value),
                      WhalePalette.accent.withValues(alpha: value),
                    ],
                  ),
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.water_outlined, size: 16, color: Colors.white),
              );
            },
          ),
          const SizedBox(width: 10),
          Text(
            '鲸盒',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          if (hint != null)
            Text(
              hint!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.breath,
    required this.color,
    required this.widthFactor,
    required this.alignEnd,
  });

  final Animation<double> breath;
  final Color color;
  final double widthFactor;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: breath,
      builder: (context, _) {
        final alpha = 0.55 + breath.value * 0.45;
        return Align(
          alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: widthFactor,
            child: Column(
              crossAxisAlignment:
                  alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  height: 12,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: alpha),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 12,
                  width: 140,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: alpha * 0.7),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onSend,
    required this.accent,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final Future<void> Function() onSend;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
              decoration: InputDecoration(
                hintText: '在鲸盒里说点什么…',
                fillColor: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.6),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 46,
            height: 46,
            child: FilledButton(
              onPressed: sending ? null : () => onSend(),
              style: FilledButton.styleFrom(
                padding: EdgeInsets.zero,
                backgroundColor: accent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.arrow_upward_outlined, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
