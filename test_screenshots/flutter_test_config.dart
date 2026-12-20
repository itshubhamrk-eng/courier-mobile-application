import 'dart:async';

import 'package:branch_ops/core/scan_sound.dart';

import '../test/support/scan_tones.dart';

/// No audio plugin in tests: scan sounds are recorded, as in test/flutter_test_config.dart.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ScanSound.tones = scanTones;
  await testMain();
}
