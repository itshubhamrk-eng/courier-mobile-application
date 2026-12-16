import 'dart:async';

import 'package:branch_ops/core/scan_sound.dart';
import 'package:branch_ops/core/widgets/movable_shutter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/scan_tones.dart';

/// No audio plugin in tests: scan sounds are recorded in [scanTones].
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ScanSound.tones = scanTones;
  setUp(scanTones.played.clear);
  // No secure-storage plugin in tests: the Scan button's spot is kept in memory.
  setUp(() {
    MovableShutter.store = _MemorySpots();
    MovableShutter.clearCache();
  });
  await testMain();
}

class _MemorySpots implements ShutterSpotStore {
  final _values = <String, String>{};
  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
}
