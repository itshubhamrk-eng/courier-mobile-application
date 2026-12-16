import 'package:branch_ops/core/scan_sound.dart';
import 'package:branch_ops/core/widgets/scanner_page.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/scan_tones.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('accepted scan plays the ok tone, refused scan the error tone', () {
    ScanSound.of(const ScanFeedback('BK-1 scanned.', ok: true));
    ScanSound.of(const ScanFeedback('BK-9 is not eligible for this manifest.'));
    expect(scanTones.played, [true, false]);
  });

  test('a pending scan (still being looked up) plays nothing', () {
    ScanSound.of(const ScanFeedback('Looking up AWB1…', ok: true, pending: true));
    expect(scanTones.played, isEmpty);
  });
}
