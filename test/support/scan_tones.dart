import 'package:branch_ops/core/scan_sound.dart';

/// Records scan sounds instead of playing them: true = accepted tone, false = error tone.
class RecordingTones implements ScanTones {
  final played = <bool>[];

  @override
  void play({required bool ok}) => played.add(ok);
}

/// Installed for every test by flutter_test_config.dart and cleared before each one.
final scanTones = RecordingTones();
