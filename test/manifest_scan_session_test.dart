import 'package:branch_ops/features/loading_sheet/data/manifest_scan_session.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:flutter_test/flutter_test.dart';

ShipmentSummary _s(String id, String awb, {int? packages = 3}) =>
    ShipmentSummary(id: id, shipmentNumber: 'SN-$id', trackingNumber: awb, status: 'BOOKED', packages: packages);

void main() {
  final eligible = [_s('s1', 'A'), _s('s2', 'B', packages: 1)];

  test('single mode: one label of a 3-piece shipment ticks it but only that label is out-scanned', () {
    final m = ManifestScanSession();
    final fb = m.onCode('A-002', eligible);
    expect(fb.ok, isTrue);
    expect(m.lastAddedId, 's1');
    expect(m.isScanned('s1'), isTrue);
    expect(m.outScanIds({'s1'}), isEmpty, reason: 'the server would record all 3 packages as loaded');
    expect(m.partial({'s1'}).single.scanned, {2});
  });

  test('single mode accepts the shipment-level code too, but it out-scans no package', () {
    final m = ManifestScanSession();
    expect(m.onCode('A', eligible).ok, isTrue);
    expect(m.outScanIds({'s1'}), isEmpty);
    expect(m.partial({'s1'}).single.scanned, isEmpty);
    expect(m.onCode('B', eligible).ok, isTrue);
    expect(m.outScanIds({'s2'}), ['s2'], reason: 'one package, so the shipment code is its label');
  });

  test('every piece: needs all pieces', () {
    final m = ManifestScanSession()..everyPiece = true;
    m.onCode('A-001', eligible);
    m.onCode('A-002', eligible);
    expect(m.outScanIds({'s1'}), isEmpty);
    expect(m.incomplete({'s1'}).single.trackingNumber, 'A');
    m.onCode('A-003', eligible);
    expect(m.outScanIds({'s1'}), ['s1']);
    expect(m.incomplete({'s1'}), isEmpty);
  });

  test('every piece: shipment-level code on multi-piece asks for a package label', () {
    final m = ManifestScanSession()..everyPiece = true;
    final fb = m.onCode('A', eligible);
    expect(fb.ok, isFalse);
    expect(m.lastAddedId, isNull);
    expect(m.onCode('B', eligible).ok, isTrue);
    expect(m.outScanIds({'s2'}), ['s2']);
  });

  test('toggling everyPiece: a shipment goes out whole only once every label is scanned', () {
    final m = ManifestScanSession();
    m.onCode('A-001', eligible);
    expect(m.outScanIds({'s1'}), isEmpty);
    m.everyPiece = true;
    m.onCode('A-002', eligible);
    m.onCode('A-003', eligible);
    m.everyPiece = false;
    expect(m.outScanIds({'s1'}), ['s1']);
    expect(m.partial({'s1'}), isEmpty);
  });

  test('hand-ticked, never scanned is not out-scanned; deselected scanned is not either', () {
    final m = ManifestScanSession();
    m.onCode('B', eligible);
    expect(m.outScanIds({'s1', 's2'}), ['s2']);
    expect(m.outScanIds({'s1'}), isEmpty);
    expect(m.partial({'s1'}), isEmpty);
  });

  test('not eligible and duplicates', () {
    final m = ManifestScanSession();
    final fb = m.onCode('ZZZ', eligible);
    expect(fb.ok, isFalse);
    expect(fb.message, 'This shipment is not eligible for this manifest.');
    m.onCode('A-001', eligible);
    final dup = m.onCode('A-001', eligible);
    expect(dup.ok, isFalse);
    expect(dup.message, 'Already scanned.');
    expect(m.lastAddedId, isNull);
  });

  test('forget clears a shipment', () {
    final m = ManifestScanSession();
    m.onCode('A-001', eligible);
    m.forget('s1');
    expect(m.isScanned('s1'), isFalse);
    expect(m.tallyOf('s1'), isNull);
  });

  test('a package typed as printed on the label: shipment no. and package number', () {
    final m = ManifestScanSession()..everyPiece = true;
    for (final typed in ['sn-s1-1', 'SN-s1 2', 'SN-s1-003']) {
      expect(m.onCode(typed, eligible).ok, isTrue, reason: typed);
    }
    expect(m.outScanIds({'s1'}), ['s1']);
    expect(m.onCode('SN-s1-4', eligible).message, contains('out of range'));
  });

  test('a number that is itself a shipment is never read as a package of another', () {
    final both = [
      const ShipmentSummary(id: 'a', shipmentNumber: 'B1', trackingNumber: 'X', status: 'BOOKED', packages: 3),
      const ShipmentSummary(id: 'b', shipmentNumber: 'B1-2', trackingNumber: 'Y', status: 'BOOKED', packages: 1),
    ];
    final m = ManifestScanSession();
    m.onCode('B1-2', both);
    expect(m.lastAddedId, 'b');
  });
}
