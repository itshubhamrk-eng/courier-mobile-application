import 'dart:async';

import 'package:branch_ops/router.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// A credit (TBB) shipment booked before its customer has a rate is marked "Rate not set".
void main() {
  Future<void> open(WidgetTester t, String path, {required bool? rateNotSet, String role = 'COMPANY_ADMIN'}) async {
    final row = {
      'id': 's1',
      'shipmentNumber': 'DKT-1',
      'trackingNumber': 'AWB1',
      'status': 'BOOKED',
      'paymentModeId': 'pm-tbb',
      'rateNotSet': ?rateNotSet,
    };
    final c = await pumpSignedInApp(t, (r) async {
      return switch (r.path) {
        '/api/v1/shipments' => (
          status: 200,
          body: ok({
            'content': [row],
            'page': 0,
            'totalPages': 1,
            'totalElements': 1,
            'last': true,
          }),
        ),
        '/api/v1/shipments/s1' => (status: 200, body: ok(row)),
        '/api/v1/shipments/s1/charges' => (status: 200, body: ok({'freight': 0, 'gstAmount': 0, 'netAmount': 0})),
        _ => (status: 200, body: ok(null)),
      };
    }, roles: [role]);
    unawaited(c.read(routerProvider).push(path));
    await t.pumpAndSettle();
    expect(find.text('DKT-1'), findsWidgets);
  }

  for (final path in ['/bookings', '/shipments/s1']) {
    testWidgets('$path marks a shipment without a rate', (t) async {
      await open(t, path, rateNotSet: true);
      expect(find.text('Rate not set'), findsOneWidget);
    });

    testWidgets('$path: no mark when the rate is set, or on an older server', (t) async {
      await open(t, path, rateNotSet: false);
      expect(find.text('Rate not set'), findsNothing);
      await open(t, path, rateNotSet: null);
      expect(find.text('Rate not set'), findsNothing);
    });
  }

  testWidgets('shipment page: an admin never sees 0 as the price', (t) async {
    await open(t, '/shipments/s1', rateNotSet: true);
    expect(find.text('Not set'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      expect(find.text('₹0.00'), findsNothing);
      expect(find.text('Charges'), findsNothing);
      await t.drag(find.byType(Scrollable).last, const Offset(0, -350));
      await t.pumpAndSettle();
    }
  });

  testWidgets('shipment page: staff see the mark too', (t) async {
    await open(t, '/shipments/s1', rateNotSet: true, role: 'BOOKING_OPERATOR');
    expect(find.text('Rate not set'), findsOneWidget);
  });
}
