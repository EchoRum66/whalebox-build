import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/whale_prefs.dart';
import '../onboarding_ui/access_step.dart';
import '../onboarding_ui/appearance_step.dart';
import '../onboarding_ui/connect_page.dart';
import '../onboarding_ui/onboarding_scaffold.dart';
import '../onboarding_ui/runtime_choice.dart';
import '../onboarding_ui/welcome_page.dart';

/// 首启的几步。顺序照 dsh-go `ui/onboarding/onboarding_flow.dart`：
///
/// ```
/// welcome → runtime（怎么用） → appearance（外观） → access（能力） → apiKey（连接）
/// ```
///
/// dsh-go 在上面还多两步：`finishing`（等 App 内 PRoot 解包完）和
/// `connect_page` 里的 `_AwaitRuntime`。鲸盒不内置运行时，本机引擎是外部
/// `dsh web`，所以没有「等解包」这一步；其余屏数、进度点、按钮措辞与
/// dsh-go 对齐（进度条只数后四个问题：runtime / appearance / access / apiKey）。
enum OnboardingStep { welcome, runtime, appearance, access, apiKey }

class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  OnboardingStep _step = OnboardingStep.welcome;
  DateTime? _since;
  OnboardingMode? _mode;

  /// 进度条数的那几步（welcome 与结束不数）。
  static const List<OnboardingStep> _counted = <OnboardingStep>[
    OnboardingStep.runtime,
    OnboardingStep.appearance,
    OnboardingStep.access,
    OnboardingStep.apiKey,
  ];

  void _go(OnboardingStep next) {
    setState(() {
      _step = next;
      _since = DateTime.now();
    });
  }

  Future<void> _finish() async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs != null) {
      final mode = _mode ?? OnboardingMode.local;
      prefs.setupMode = mode.name;
      prefs.onboarded = true;
      // 「和角色聊天」把冷启动落点一起定好；之后可在设置里改。
      if (mode == OnboardingMode.tavern) prefs.startupTarget = 'tavern';
    }
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final Widget page = switch (_step) {
      OnboardingStep.welcome => WelcomePage(onStart: () => _go(OnboardingStep.runtime)),
      OnboardingStep.runtime => RuntimeChoiceView(
        mode: _mode,
        onSelect: (mode) => setState(() => _mode = mode),
        onContinue: () => _go(OnboardingStep.appearance),
      ),
      OnboardingStep.appearance => AppearanceStepPage(onDone: () => _go(OnboardingStep.access)),
      OnboardingStep.access => AccessStepPage(onDone: () => _go(OnboardingStep.apiKey)),
      OnboardingStep.apiKey => ConnectPage(onDone: () => unawaited(_finish())),
    };
    final index = _counted.indexOf(_step);
    return OnboardingSwitcher(
      child: KeyedSubtree(
        key: ValueKey<OnboardingStep>(_step),
        child: index < 0
            ? page
            : OnboardingProgress(
                step: index + 1,
                steps: _counted.length,
                since: _since,
                child: page,
              ),
      ),
    );
  }
}
