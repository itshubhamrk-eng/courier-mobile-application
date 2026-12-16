import 'package:branch_ops/core/widgets/scan_trigger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 12, 16, 10);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('codes the camera sees are not taken until Scan is pressed', () {
    final g = ScanTrigger();
    expect(g.seen('AWB1', at(0)), isNull);
    expect(g.seen('AWB1', at(100)), isNull);
  });

  test('press takes the code in view right now', () {
    final g = ScanTrigger();
    g.seen('AWB1', at(0));
    expect(g.press(at(300)), 'AWB1');
    expect(g.armed, isFalse);
  });

  test('a code seen a while ago is stale: press waits for the next one', () {
    final g = ScanTrigger();
    g.seen('OLD', at(0));
    expect(g.press(at(2000)), isNull);
    expect(g.armed, isTrue);
    expect(g.seen('AWB2', at(2500)), 'AWB2');
    expect(g.armed, isFalse);
    expect(g.seen('AWB3', at(2600)), isNull, reason: 'one press, one code');
  });

  test('pressing again scans the same label again (the page says "already scanned")', () {
    final g = ScanTrigger();
    g.seen('AWB1', at(0));
    expect(g.press(at(100)), 'AWB1');
    g.seen('AWB1', at(200));
    expect(g.press(at(300)), 'AWB1');
  });

  test('nothing seen within the wait: the press times out', () {
    final g = ScanTrigger();
    expect(g.press(at(0)), isNull);
    expect(g.timedOut(at(1000)), isFalse);
    expect(g.timedOut(at(3100)), isTrue);
    expect(g.armed, isFalse);
    expect(g.seen('AWB1', at(3200)), isNull);
  });
}
