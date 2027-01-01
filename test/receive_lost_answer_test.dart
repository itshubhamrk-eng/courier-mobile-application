import 'dart:async';

import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// The server raises a new shortage ticket each time a short receipt is sent, so a receipt whose
/// answer was lost must never be sent again without looking first.
void main() {
  late List<RequestOptions> sent;

  /// What the server answers per send: 'lost' (times out) or 'ok'.
  late List<String> answers;
  late List<Map<String, dynamic>> shipments;
  Completer<void>? hold;

  /// Runs when a receipt arrives, to change what the shipments look like after.
  void Function()? onReceipt;

  Map<String, dynamic> parcel(String id, {int pkg = 1, String status = 'DISPATCHED'}) => {
    'id': id,
    'shipmentNumber': 'B-$id',
    'trackingNumber': 'AWB$id',
    'status': status,
    'numberOfPackages': pkg,
  };

  setUp(() {
    sent = [];
    answers = [];
    hold = null;
    onReceipt = null;
  });

  Future<void> open(WidgetTester tester) async {
    final container = await pumpSignedInApp(
      tester,
      permissions: const ['DASHBOARD_READ', 'SHIPMENT_READ', 'MANIFEST_READ', 'MANIFEST_RECEIVE'],
      (r) async {
        switch (r.path) {
          case '/api/v1/manifests/m1':
            return (
              status: 200,
              body: ok({'id': 'm1', 'manifestNumber': 'PK-1', 'status': 'DISPATCHED', 'bookingBranchId': 'branch-1'}),
            );
          case '/api/v1/manifests/m1/shipments':
            return (status: 200, body: ok(shipments));
          case '/api/v1/shipment-movement/in-scan':
            final answer = answers[sent.length];
            sent.add(r);
            await hold?.future;
            onReceipt?.call();
            if (answer == 'lost') throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
            return (
              status: 200,
              body: ok({'results': <Object>[], 'successCount': 0, 'failureCount': 0, 'shortageTicketNumber': 'TKT-1'}),
            );
          default:
            return (status: 200, body: ok(null));
        }
      },
    );
    tester.view.physicalSize = const Size(400, 1400);
    unawaited(container.read(routerProvider).push('/receive/m1'));
    await tester.pumpAndSettle();
  }

  Future<void> scan(WidgetTester tester, String code) async {
    await tester.enterText(find.widgetWithText(TextField, 'Scan every package label'), code);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  /// The result animation keeps running, so settle by time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm receipt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await settle(tester);
  }

  /// Closes the "not confirmed" message.
  Future<void> closeFailure(WidgetTester tester) async {
    expect(find.textContaining('connection dropped'), findsOneWidget);
    await tester.tapAt(const Offset(200, 5)); // outside the card
    await tester.pumpAndSettle();
  }

  testWidgets('saved though the answer was lost: shown as received, nothing sent again', (tester) async {
    shipments = [parcel('1'), parcel('2', pkg: 2)];
    answers = ['lost'];
    // A parcel from the customer leaves the pickup manifest once received.
    onReceipt = () => shipments = [parcel('2', pkg: 2)];
    await open(tester);
    await scan(tester, 'AWB1-001');
    await confirm(tester);
    expect(sent, hasLength(1));
    expect(find.text('1 received'), findsOneWidget);
    expect(find.textContaining('shortage ticket'), findsOneWidget, reason: 'one short: its ticket was raised too');
  });

  testWidgets('not saved: Confirm again sends it once more', (tester) async {
    shipments = [parcel('1')];
    answers = ['lost', 'ok'];
    await open(tester);
    await scan(tester, 'AWB1-001');
    await confirm(tester);
    expect(find.text('1 received'), findsNothing);
    await closeFailure(tester);
    await confirm(tester);
    expect(sent, hasLength(2));
  });

  testWidgets('saved late: Confirm again finds it and does not send', (tester) async {
    shipments = [parcel('1')];
    answers = ['lost'];
    await open(tester);
    await scan(tester, 'AWB1-001');
    await confirm(tester);
    await closeFailure(tester);
    shipments = [parcel('1', status: 'IN_SCAN')];
    await confirm(tester);
    expect(sent, hasLength(1));
    expect(find.text('1 received'), findsOneWidget);
  });

  testWidgets('only short parcels: cannot be checked, so asks before sending again, even after more scans', (
    tester,
  ) async {
    shipments = [parcel('1', pkg: 2)];
    answers = ['lost', 'ok'];
    await open(tester);
    await scan(tester, 'AWB1-001');
    await confirm(tester);
    await closeFailure(tester);
    await scan(tester, 'AWB1-002');
    await confirm(tester);
    expect(find.text('Send again?'), findsOneWidget);
    expect(sent, hasLength(1));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    await confirm(tester);
    await tester.tap(find.text('Send again'));
    await settle(tester);
    expect(sent, hasLength(2));
  });

  testWidgets('a scan while the receipt is being sent is refused', (tester) async {
    shipments = [parcel('1', pkg: 2)];
    answers = ['ok'];
    hold = Completer<void>();
    await open(tester);
    await scan(tester, 'AWB1-001');
    await confirm(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Scan every package label'), 'AWB1-002');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('1/2 pkg'), findsOneWidget);
    expect((sent.single.data as Map)['scannedPackages'], ['AWB1-001']);
    hold!.complete();
    await settle(tester);
  });
}
