import 'dart:async';

import 'package:branch_ops/router.dart';
import 'package:branch_ops/features/documents/pdf_documents.dart';
import 'package:branch_ops/features/documents/document_service.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// Owner's rule: only Company Admin sees what a TBB (credit) customer is charged.
void main() {
  const paid = Option(id: 'pm-paid', code: 'PAID', name: 'Paid');
  const tbb = Option(id: 'pm-tbb', code: 'TBB', name: 'To Be Billed');
  const account = Option(id: 'pm-acc', code: 'MONTHLY', name: 'Monthly', flags: {'requiresCreditAccount': true});

  Future<void> openShipment(
    WidgetTester t, {
    required String mode,
    List<String> roles = const ['BOOKING_OPERATOR'],
    bool hiddenByServer = false,
    bool modesDown = false,
  }) async {
    final c = await pumpSignedInApp(t, (r) async {
      return switch (r.path) {
        '/api/v1/shipments/s1' => (
          status: 200,
          body: ok({
            'id': 's1',
            'shipmentNumber': 'DKT-1',
            'trackingNumber': 'AWB1',
            'status': 'BOOKED',
            'paymentModeId': mode,
            'declaredValue': 7000,
          }),
        ),
        '/api/v1/shipments/s1/charges' => (
          status: 200,
          body: ok(
            hiddenByServer
                ? {'freight': null, 'netAmount': null, 'chargesHidden': true}
                : {'freight': 350, 'gstAmount': 62, 'netAmount': 412},
          ),
        ),
        '/api/v1/master/payment-modes' =>
          modesDown
              ? (status: 500, body: errorBody('down'))
              : (
                  status: 200,
                  body: ok({
                    'content': [
                      {'id': 'pm-paid', 'code': 'PAID', 'name': 'Paid'},
                      {'id': 'pm-tbb', 'code': 'TBB', 'name': 'To Be Billed'},
                      {'id': 'pm-acc', 'code': 'MONTHLY', 'name': 'Monthly', 'requiresCreditAccount': true},
                    ],
                  }),
                ),
        _ => (status: 200, body: ok(null)),
      };
    }, roles: roles);
    unawaited(c.read(routerProvider).push('/shipments/s1'));
    await t.pumpAndSettle();
    expect(find.text('DKT-1'), findsWidgets);
  }

  Finder all(String text) => find.textContaining(text, skipOffstage: false);

  Future<void> expectHidden(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      expect(all('412'), findsNothing);
      expect(all('350'), findsNothing);
      expect(find.text('Charges'), findsNothing);
      await t.drag(find.byType(Scrollable).last, const Offset(0, -350));
      await t.pumpAndSettle();
    }
  }

  testWidgets('shipment page: a TBB booking shows Credit, no charges', (t) async {
    await openShipment(t, mode: 'pm-tbb');
    expect(find.text('Credit'), findsOneWidget);
    await expectHidden(t);
  });

  testWidgets('shipment page: any mode billed to a credit account is hidden too', (t) async {
    await openShipment(t, mode: 'pm-acc');
    await expectHidden(t);
  });

  testWidgets('shipment page: amounts the server hid show Credit, never ₹0', (t) async {
    await openShipment(t, mode: 'pm-tbb', hiddenByServer: true);
    expect(find.text('Credit'), findsOneWidget);
    expect(all('₹0'), findsNothing);
    await expectHidden(t);
  });

  testWidgets('shipment page: no amount while the payment mode is unknown', (t) async {
    await openShipment(t, mode: 'pm-tbb', modesDown: true);
    await expectHidden(t);
  });

  testWidgets('shipment page: Company Admin sees TBB amounts', (t) async {
    await openShipment(t, mode: 'pm-tbb', roles: ['COMPANY_ADMIN']);
    expect(find.text('₹412.00'), findsWidgets);
  });

  testWidgets('shipment page: a paid booking still shows its amount', (t) async {
    await openShipment(t, mode: 'pm-paid');
    expect(find.text('₹412.00'), findsWidgets);
  });

  test('shipment copy: credit bookings print no amounts for staff', () {
    CopyPayment copy(Option? mode, {bool admin = false, bool serverHid = false, bool loaded = true}) =>
        copyPayment(mode, seesTbb: admin, hiddenByServer: serverHid, modesLoaded: loaded);
    expect(copy(paid).billedLater, isFalse);
    expect(copy(tbb).billedLater, isTrue);
    expect(copy(tbb, admin: true).billedLater, isTrue, reason: 'the web copy prints no TBB amounts for anyone');
    expect(copy(account).billedLater, isTrue);
    expect(copy(account).text, 'CREDIT');
    expect(copy(account, admin: true).billedLater, isFalse);
    expect(copy(paid, serverHid: true).billedLater, isTrue);
    expect(copy(null, loaded: false).billedLater, isTrue);
    expect(copy(null, loaded: false, admin: true).billedLater, isFalse);
  });
}
