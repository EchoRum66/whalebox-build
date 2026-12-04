import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 当前版本号。
///
/// 与 `pubspec.yaml` 的 version 前缀保持一致（0.1.1+2 → '0.1.1'）。
/// 出包前由 `tooling/check-version.sh` 校验两者一致，避免界面显示旧版本。
const String kWhaleBoxVersion = '0.1.13';

/// 版本号 provider（关于页、面板头部共用）。
final bootVersionProvider = Provider<String>((ref) => kWhaleBoxVersion);

/// 包名（关于页展示用）。
const String kWhaleBoxPackage = 'io.github.echorum66.whalebox';
