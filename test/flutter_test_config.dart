import 'dart:async';

import 'package:branch_ops/core/scan_sound.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/scan_tones.dart';

/// No audio plugin in tests: scan sounds are recorded in [scanTones].
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ScanSound.tones = scanTones;
  setUp(scanTones.played.clear);
  await testMain();
}
