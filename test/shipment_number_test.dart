import 'dart:async';

import 'package:branch_ops/core/format.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:branch_ops/router.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  group('shipmentNo', () {
    test('shows the shipment number when there is one', () {
      expect(shipmentNo('PUN-26-1058', 'AL10058'), 'PUN-26-1058');
    });

    test('falls back to the tracking number when it is null, empty or blank', () {
      expect(shipmentNo(null, 'AL10058'), 'AL10058');
      expect(shipmentNo('', 'AL10058'), 'AL10058');
      expect(shipmentNo('  ', 'AL10058'), 'AL10058');
    });

    test('models expose the same rule as displayNo', () {
      const withNo = ShipmentSummary(
        id: 's',
        shipmentNumber: 'PUN-26-1058',
        trackingNumber: 'AL10058',
        status: 'BOOKED',
      );
      const without = ShipmentSummary(id: 's', shipmentNumber: '', trackingNumber: 'AL10058', status: 'BOOKED');
      expect(withNo.displayNo, 'PUN-26-1058');
      expect(without.displayNo, 'AL10058');
    });
  });

  testWidgets('bookings list row shows the shipment number, not the AWB', (t) async {
    final c = await pumpSignedInApp(t, (r) async {
      if (r.path == '/api/v1/shipments') {
        return (
          status: 200,
          body: ok({
            'content': [
              {'id': 's1', 'shipmentNumber': 'PUN-26-1058', 'trackingNumber': 'AL10058', 'status': 'BOOKED'},
            ],
            'last': true,
          }),
        );
      }
      return (status: 200, body: ok(null));
    });
    unawaited(c.read(routerProvider).push('/bookings'));
    await t.pumpAndSettle();

    expect(find.text('PUN-26-1058'), findsOneWidget);
    expect(find.text('AL10058'), findsNothing);
  });
}
