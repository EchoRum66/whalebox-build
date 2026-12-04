// 从 dsh-go `ui/engine_settings/field_sheets.dart` 摘出的两支视觉件：
// 弹层主控件外面的卡片级玻璃（[SheetCard]）与数字步进器的圆形加减键（[StepKey]）。
//
// 原文件剩下的部分（showNumberSheet / showTextSheet / TextFieldSheet 等）绑着
// 引擎设置的 schema 与状态（SchemaMeta、FieldUnit、engine_settings_state），
// 不属于视觉基础件，留在原仓库。

import 'package:flutter/material.dart';

import 'theme/glass.dart';
import 'theme/shapes.dart';
import 'theme/surfaces.dart';

/// Card-tier glass around a sheet's main control.
class SheetCard extends StatelessWidget {
  const SheetCard({super.key, required this.child, this.padding = const EdgeInsets.all(12)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => GlassSurface(
    tier: GlassTier.card,
    borderRadius: AppShape.radiusLg,
    child: Padding(padding: padding, child: child),
  );
}

/// A 44 round key with a 22 glyph: the stepper's − and +.
class StepKey extends StatelessWidget {
  const StepKey({super.key, required this.icon, required this.tooltip, required this.onPressed});

  /// 键的直径。原在 `NumberFieldSheet.keySize` 里，这里按同一数值独立定义。
  static const double size = 44;

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: scheme.onSurface.withValues(alpha: dark ? 0.1 : 0.06),
              shape: const CircleBorder(),
            ),
            child: SizedBox.square(
              dimension: StepKey.size,
              child: Icon(icon, size: 22, color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.3)),
            ),
          ),
        ),
      ),
    );
  }
}
