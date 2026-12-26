import 'package:branch_ops/features/drs/data/receive_tally.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:flutter_test/flutter_test.dart';

ShipmentSummary _s(String no, String awb, {int? packages}) =>
    ShipmentSummary(id: awb, shipmentNumber: no, trackingNumber: awb, status: 'DISPATCHED', packages: packages);

void main() {
  ManifestReceiveTally tally() =>
      ManifestReceiveTally(manifestNumber: 'THC-1', shipments: [_s('B1', 'AWB1', packages: 2), _s('B2', 'AWB2')]);

  test('a shipment counts only once every package label is scanned', () {
    final t = tally();
    expect(t.scan('AWB1-001').message, 'B1: 1 of 2 packages');
    expect(t.complete, isEmpty);
    final f = t.scan('AWB1-002');
    expect(f.message, 'B1 received (1 of 2)');
    expect(f.finished, isFalse);
    expect(t.complete.single.trackingNumber, 'AWB1');
    expect(t.short.single.trackingNumber, 'AWB2');
    expect(t.packagesScanned, 2);
    expect(t.packagesTotal, 3);
  });

  test('the shipment no. alone is enough only for a one-package shipment', () {
    final t = tally();
    final f = t.scan('B1');
    expect(f.ok, isFalse);
    expect(f.message, contains('scan each package label'));
    expect(t.scan('B2').finished, isFalse);
    expect(t.complete.single.trackingNumber, 'AWB2');
  });

  test('typed shipment no. and package number, as printed on the label', () {
    final t = tally();
    expect(t.scan('b1-2').ok, isTrue);
    expect(t.scan('B1 1').ok, isTrue);
    expect(t.complete.single.trackingNumber, 'AWB1');
    expect(t.scan('B1-3').message, 'B1 has only 2 packages');
  });

  test('duplicates and strangers', () {
    final t = tally();
    t.scan('AWB1-001');
    expect(t.scan('AWB1-001').message, 'That package of B1 is already scanned');
    expect(t.scan('AWB1-001').ok, isTrue);
    final f = t.scan('ZZZ9');
    expect(f.ok, isFalse);
    expect(f.message, 'This shipment is not on manifest THC-1');
    expect(t.packagesScanned, 1);
  });

  test('scanned package ids go to the server, finished when all are in', () {
    final t = tally();
    t.scan('AWB2');
    t.scan('AWB1-002');
    expect(t.scan('AWB1-001').finished, isTrue);
    expect(t.scannedPackages, ['AWB1-001', 'AWB1-002', 'AWB2-001']);
    t.clear();
    expect(t.scannedPackages, isEmpty);
    expect(t.anyScanned, isFalse);
  });
}
