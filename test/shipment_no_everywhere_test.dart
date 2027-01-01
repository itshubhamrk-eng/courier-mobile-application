import 'package:branch_ops/core/format.dart';
import 'package:branch_ops/core/scan_code.dart';
import 'package:branch_ops/core/widgets/scanner_page.dart';
import 'package:branch_ops/features/drs/data/drs_repository.dart';
import 'package:branch_ops/features/drs/data/receive_tally.dart';
import 'package:branch_ops/features/loading_sheet/data/manifest_scan_session.dart';
import 'package:branch_ops/features/quick_scan/data/package_tally.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:branch_ops/features/thc/data/thc_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner's rule: people see the shipment no., never the AWB.
void main() {
  final s = ShipmentSummary.fromJson({
    'id': 's1',
    'shipmentNumber': '1059175',
    'trackingNumber': 'AWB100',
    'status': 'DISPATCHED',
    'numberOfPackages': 2,
  });

  group('a label whose barcode holds the shipment no. reads like one that holds the AWB', () {
    for (final label in ['AWB100-002', '1059175-002']) {
      test(label, () {
        final tally = PackageTally(trackingNumber: 'AWB100', shipmentNumber: '1059175', quantity: 2);
        expect(tally.scan(label), ScanAck.added);
        expect(tally.packageId(tally.scanned.single), 'AWB100-002', reason: 'the server still gets its own id');
        expect(matchesScan(trackingNumber: 'AWB100', shipmentNumber: '1059175', raw: label), isTrue);
        expect(scanCandidates('1059175-002'), contains('1059175'), reason: 'looked up on the server by shipment no.');

        final receive = ManifestReceiveTally(manifestNumber: 'MFT-1', shipments: [s]);
        final ScanFeedback f = receive.scan(label);
        expect(f.ok, isTrue);
        expect(f.message, '1059175: 1 of 2 packages');
        expect(receive.scannedPackages, ['AWB100-002']);

        expect((ManifestScanSession()..everyPiece = true).onCode(label, [s]).ok, isTrue);
      });
    }
  });

  test('server messages say shipment number', () {
    expect(shipmentWords('No such tracking number.'), 'No such shipment number.');
    expect(
      shipmentWords("Provided AWB/shipment number does not match this shipment's own record."),
      "Provided shipment number does not match this shipment's own record.",
    );
    expect(shipmentWords('Could not read a shipment/AWB number.'), 'Could not read a shipment number.');
    expect(shipmentWords('Unknown AWB.'), 'Unknown shipment number.');
    expect(shipmentWords('Out scan pending for AWB1'), 'Out scan pending for AWB1', reason: 'a number is kept');
    expect(shipmentWords('AWB-100 is on hold'), 'AWB-100 is on hold');
    expect(shipmentWords(null), isNull);
    final j = {'reference': 'AWB1', 'success': false, 'message': 'No such tracking number.'};
    expect(OutScanOutcome.fromJson(j).message, 'No such shipment number.');
    expect(MovementOutcome.fromJson(j).message, 'No such shipment number.');
  });
}
