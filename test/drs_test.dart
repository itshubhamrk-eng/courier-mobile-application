import 'dart:async';

import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/features/drs/data/drs_repository.dart';
import 'package:branch_ops/features/drs/presentation/drs_widgets.dart';
import 'package:branch_ops/core/widgets/scanner_page.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/scan_tones.dart';

const _perms = [
  'DASHBOARD_READ',
  'SHIPMENT_READ',
  'MANIFEST_READ',
  'MANIFEST_RECEIVE',
  'DELIVERY_ASSIGN',
  'DELIVERY_READ',
];

final _paymentModes = ok({
  'content': [
    {'id': 'paid', 'code': 'PAID', 'name': 'Paid'},
    {'id': 'cod', 'code': 'COD', 'name': 'Cash on delivery', 'cashOnDelivery': true, 'collectAtDelivery': true},
    {'id': 'topay', 'code': 'TOPAY', 'name': 'To pay', 'collectAtDelivery': true},
  ],
});

void main() {
  test('collect label follows the payment mode flags', () {
    const modes = [
      Option(id: 'paid', code: 'PAID', name: 'Paid'),
      Option(id: 'cod', code: 'COD', name: 'COD', flags: {'cashOnDelivery': true, 'collectAtDelivery': true}),
      Option(id: 'topay', code: 'TOPAY', name: 'To pay', flags: {'collectAtDelivery': true}),
    ];
    expect(collectLabel('paid', 100, modes), isNull);
    expect(collectLabel('cod', 250, modes), 'Collect ₹250.00 (COD)');
    expect(collectLabel('topay', 99.5, modes), 'Collect ₹99.50 (To-Pay)');
    expect(collectLabel('unknown', 1, modes), isNull);
  });

  group('requests', () {
    late FakeAdapter adapter;
    late DrsRepository repo;
    setUp(() {
      adapter = FakeAdapter((_) async => (status: 200, body: ok({'content': <Object>[], 'results': <Object>[]})));
      repo = DrsRepository(ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = adapter));
    });

    test('branch DRS lists received shipments for this delivery branch', () async {
      await repo.readyForDelivery('b1', DrsSource.branch);
      final q = adapter.requests.single.queryParameters;
      expect(q['deliveryBranchId'], 'b1');
      expect(q['status'], 'IN_SCAN');
    });

    test('hub direct lists unrouted shipments at the hub and its own counter bookings, once each', () async {
      Map<String, dynamic> row(String id, String created) => {
        'id': id,
        'shipmentNumber': id,
        'trackingNumber': id,
        'status': 'X',
        'createdDate': created,
      };
      adapter.handler = (r) async => (
        status: 200,
        body: ok({
          'content': r.queryParameters['status'] == 'BOOKED'
              ? [row('HB-PUN-000039', '2027-01-02T09:00:00'), row('dup', '2027-01-01T08:00:00')]
              : [row('dup', '2027-01-01T08:00:00'), row('ready', '2027-01-02T10:00:00')],
        }),
      );
      final list = await repo.readyForDelivery('hub', DrsSource.hubDirect);

      final qs = [for (final r in adapter.requests) r.queryParameters];
      expect(qs, hasLength(2));
      for (final q in qs) {
        expect([q['currentLocationId'], q['unassignedDeliveryBranch'], q['sort']], ['hub', true, 'createdDate,asc']);
      }
      final ready = qs.singleWhere((q) => q['status'] == 'READY_FOR_MANIFEST');
      final booked = qs.singleWhere((q) => q['status'] == 'BOOKED');
      expect(ready.containsKey('awaitingPickup'), isFalse);
      expect(booked['awaitingPickup'], false);
      expect([for (final s in list) s.id], ['dup', 'HB-PUN-000039', 'ready']);
    });
  });

  testWidgets('pending in-scan hides a manifest with nothing left to receive', (tester) async {
    Map<String, dynamic> sheet(String id, String number) => {
      'id': id,
      'manifestNumber': number,
      'status': 'DISPATCHED',
      'bookingBranchId': 'b0',
      'shipmentCount': 2,
    };
    final container = await pumpSignedInApp(tester, permissions: _perms, (r) async {
      return switch (r.path) {
        '/api/v1/manifests' => (
          status: 200,
          body: ok({
            'content': [sheet('m1', 'THC-DONE'), sheet('m2', 'THC-HALF'), sheet('m3', 'THC-ERR')],
          }),
        ),
        '/api/v1/manifests/m1/shipments' => (
          status: 200,
          body: ok([
            {'id': 's1', 'trackingNumber': 'AWB1', 'status': 'IN_SCAN'},
            {'id': 's2', 'trackingNumber': 'AWB2', 'status': 'OUT_FOR_DELIVERY'},
          ]),
        ),
        '/api/v1/manifests/m2/shipments' => (
          status: 200,
          body: ok([
            {'id': 's3', 'trackingNumber': 'AWB3', 'status': 'IN_SCAN'},
            {'id': 's4', 'trackingNumber': 'AWB4', 'status': 'DISPATCHED'},
          ]),
        ),
        '/api/v1/manifests/m3/shipments' => (status: 500, body: {'success': false, 'message': 'boom'}),
        _ => (status: 200, body: ok(null)),
      };
    });
    container.read(routerProvider).go('/delivery');
    await tester.pumpAndSettle();

    expect(find.text('THC-DONE'), findsNothing, reason: 'every shipment already received');
    expect(find.text('THC-HALF'), findsOneWidget);
    expect(find.textContaining('1 of 2 shipments to receive'), findsOneWidget);
    expect(find.text('THC-ERR'), findsOneWidget, reason: 'kept when its shipments cannot be read');
  });

  testWidgets('receive: scan one of two, the other is reported short', (tester) async {
    RequestOptions? inScan;
    final container = await pumpSignedInApp(tester, permissions: _perms, (r) async {
      return switch (r.path) {
        '/api/v1/manifests/m1' => (
          status: 200,
          body: ok({'id': 'm1', 'manifestNumber': 'THC-1', 'status': 'DISPATCHED', 'bookingBranchId': 'b0'}),
        ),
        '/api/v1/manifests/m1/shipments' => (
          status: 200,
          body: ok([
            {'id': 's1', 'shipmentNumber': 'B1', 'trackingNumber': 'AWB1', 'status': 'DISPATCHED'},
            {'id': 's2', 'shipmentNumber': 'B2', 'trackingNumber': 'AWB2', 'status': 'DISPATCHED'},
          ]),
        ),
        '/api/v1/shipment-movement/in-scan' => () {
          inScan = r;
          return (
            status: 200,
            body: ok({
              'results': [
                {'reference': 'AWB1', 'success': true},
                {'reference': 'AWB2', 'success': false, 'message': 'Not received'},
              ],
              'successCount': 1,
              'failureCount': 1,
              'shortageTicketNumber': 'TKT-9',
            }),
          );
        }(),
        _ => (status: 200, body: ok(null)),
      };
    });
    unawaited(container.read(routerProvider).push('/receive/m1'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Scan every package label'), 'AWB1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 received'), findsOneWidget);
    expect(scanTones.played, [true], reason: 'accepted scan beeps');

    await tester.enterText(find.widgetWithText(TextField, 'Scan every package label'), 'ZZZ9');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(scanTones.played, [true, false], reason: 'a code not on the manifest buzzes');

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm receipt'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 short: it stays Dispatched, goes on the Short Shipment Report'), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    // Like the web In Scan: every shipment plus the labels scanned; the server decides.
    final body = inScan!.data as Map<String, dynamic>;
    expect(body['trackingNumbers'], ['AWB1', 'AWB2']);
    expect(body['scannedPackages'], ['AWB1-001']);
    expect(body['missingTrackingNumbers'], isEmpty);
    expect(body['manifestNumber'], 'THC-1');
    expect(find.textContaining('TKT-9'), findsOneWidget);
    expect(find.text('B2'), findsOneWidget, reason: 'a refused shipment is named by its shipment no.');
    expect(find.text('AWB2'), findsNothing);
  });

  testWidgets('receive: a two-package shipment needs both labels; no tick without scanning', (tester) async {
    final container = await pumpSignedInApp(
      tester,
      permissions: _perms,
      (r) async => switch (r.path) {
        '/api/v1/manifests/m1' => (
          status: 200,
          body: ok({'id': 'm1', 'manifestNumber': 'THC-1', 'status': 'DISPATCHED', 'bookingBranchId': 'b0'}),
        ),
        '/api/v1/manifests/m1/shipments' => (
          status: 200,
          body: ok([
            {
              'id': 's1',
              'shipmentNumber': 'B1',
              'trackingNumber': 'AWB1',
              'status': 'DISPATCHED',
              'numberOfPackages': 2,
            },
          ]),
        ),
        _ => (status: 200, body: ok(null)),
      },
    );
    unawaited(container.read(routerProvider).push('/receive/m1'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Scan every package label');

    await tester.tap(find.text('B1'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 received'), findsOneWidget, reason: 'tapping a row does not receive it');
    expect(find.text('All arrived'), findsNothing);

    await tester.enterText(field, 'AWB1-001');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 received'), findsOneWidget);
    expect(find.text('1/2 pkg'), findsOneWidget);
    expect(find.text('1 of 2 packages scanned'), findsOneWidget);

    await tester.enterText(field, 'B1-2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('1 of 1 received'), findsOneWidget);
    expect(find.text('2/2 pkg'), findsOneWidget);
  });

  testWidgets('receive: a role without Manifest Receive / Hub In Scan cannot confirm', (tester) async {
    final container = await pumpSignedInApp(
      tester,
      permissions: const ['DASHBOARD_READ', 'MANIFEST_READ'],
      (r) async => switch (r.path) {
        '/api/v1/manifests/m1' => (
          status: 200,
          body: ok({'id': 'm1', 'manifestNumber': 'THC-1', 'status': 'DISPATCHED', 'bookingBranchId': 'b0'}),
        ),
        '/api/v1/manifests/m1/shipments' => (
          status: 200,
          body: ok([
            {'id': 's1', 'shipmentNumber': 'B1', 'trackingNumber': 'AWB1', 'status': 'DISPATCHED'},
          ]),
        ),
        _ => (status: 200, body: ok(null)),
      },
    );
    unawaited(container.read(routerProvider).push('/receive/m1'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm receipt'), findsNothing);
    expect(find.textContaining('Your role cannot receive manifests'), findsOneWidget);
  });

  testWidgets('receive: thin camera strip, result bar, list below updates live, closes when all are in', (
    tester,
  ) async {
    ScanFeedback Function(String)? feed;
    VoidCallback? close;
    final feedback = <ScanFeedback>[];
    final container = await pumpSignedInApp(
      tester,
      permissions: _perms,
      (r) async => switch (r.path) {
        '/api/v1/manifests/m1' => (
          status: 200,
          body: ok({'id': 'm1', 'manifestNumber': 'THC-1', 'status': 'DISPATCHED', 'bookingBranchId': 'b0'}),
        ),
        '/api/v1/manifests/m1/shipments' => (
          status: 200,
          body: ok([
            {'id': 's1', 'shipmentNumber': 'B1', 'trackingNumber': 'AWB1', 'status': 'DISPATCHED'},
            {'id': 's2', 'shipmentNumber': 'B2', 'trackingNumber': 'AWB2', 'status': 'DISPATCHED'},
            {'id': 's3', 'shipmentNumber': 'B3', 'trackingNumber': 'AWB3', 'status': 'DISPATCHED'},
          ]),
        ),
        _ => (status: 200, body: ok(null)),
      },
      overrides: [
        inlineScannerProvider.overrideWithValue(({required onCode, required onClose}) {
          feed = onCode;
          close = onClose;
          return const SizedBox.expand(key: Key('fake-camera'));
        }),
      ],
    );
    unawaited(container.read(routerProvider).push('/receive/m1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-camera')), findsNothing);

    await tester.tap(find.byTooltip('Scan'));
    await tester.pumpAndSettle();
    final camera = find.byKey(const Key('fake-camera'));
    expect(camera, findsOneWidget);
    final screen = tester.getSize(find.byType(Scaffold).last).height;
    final h = tester.getSize(camera).height;
    expect(h, greaterThan(screen * 0.12));
    expect(h, lessThan(screen * 0.25));
    expect(find.text('Point at a label and press Scan'), findsOneWidget);
    expect(find.text('0/3'), findsOneWidget);
    expect(find.text('B1'), findsOneWidget, reason: 'list stays visible under the camera');

    for (final c in ['AWB1', 'AWB9', 'B1']) {
      feedback.add(feed!(c));
    }
    await tester.pump();
    expect(find.text('1 of 3 received'), findsOneWidget);
    expect(find.text('B1 already received'), findsOneWidget, reason: 'last result shows under the camera');
    expect(find.text('1/3'), findsOneWidget);
    expect(feedback.map((f) => f.ok), [true, false, true]);
    expect(feedback[0].message, 'B1 received (1 of 3)');
    expect(feedback[1].message, 'This shipment is not on manifest THC-1');
    expect(feedback[2].message, 'B1 already received');
    expect(camera, findsOneWidget, reason: 'camera stays open between scans');

    // A label the camera can't read is typed in while the camera stays open.
    await tester.enterText(find.byKey(const Key('manual-entry')), 'B2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('B2 received (2 of 3)'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('manual-entry'))).focusNode!.hasFocus,
      isTrue,
      reason: 'box stays ready for the next typed code',
    );
    expect(find.text('2 of 3 received'), findsOneWidget);
    expect(camera, findsOneWidget);

    close!();
    await tester.pumpAndSettle();
    expect(camera, findsNothing);

    await tester.tap(find.byTooltip('Scan'));
    await tester.pumpAndSettle();
    feedback
      ..add(feed!('AWB2-001'))
      ..add(feed!('AWB3'));
    await tester.pumpAndSettle();
    expect(feedback.last.finished, isTrue);
    expect(find.text('3 of 3 received'), findsOneWidget);
    expect(camera, findsNothing, reason: 'all received, camera closes');
  });

  testWidgets('new DRS: partner, select all, generate, refused shipment listed', (tester) async {
    final calls = <RequestOptions>[];
    final container = await pumpSignedInApp(tester, permissions: _perms, (r) async {
      return switch (r.path) {
        '/api/v1/shipments' => (
          status: 200,
          body: ok({
            'content': [
              {
                'id': 's1',
                'shipmentNumber': 'B1',
                'trackingNumber': 'AWB1',
                'status': 'IN_SCAN',
                'receiverName': 'Ravi',
                'paymentModeId': 'cod',
                'netAmount': 250,
              },
              {
                'id': 's2',
                'shipmentNumber': 'B2',
                'trackingNumber': 'AWB2',
                'status': 'IN_SCAN',
                'receiverName': 'Asha',
              },
            ],
          }),
        ),
        '/api/v1/master/payment-modes' => (status: 200, body: _paymentModes),
        '/api/v1/users' => (
          status: 200,
          body: ok({
            'content': [
              {'id': 'u9', 'displayName': 'Partner Pat', 'mobile': '9000000009'},
            ],
          }),
        ),
        '/api/v1/vehicles' => (status: 200, body: ok(<Object>[])),
        '/api/v1/shipment-movement/out-for-delivery' => () {
          calls.add(r);
          return (
            status: 200,
            body: ok({
              'drsNumber': 'DRS-77',
              'successCount': 1,
              'failureCount': 1,
              'results': [
                {'reference': 'B1', 'success': true},
                {'reference': 'B2', 'success': false, 'message': 'Not at this branch'},
              ],
            }),
          );
        }(),
        _ => (status: 200, body: ok(null)),
      };
    });
    unawaited(container.read(routerProvider).push('/drs/new'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Collect ₹250.00 (COD)'), findsOneWidget);
    await tester.tap(find.text('Pick delivery partner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Partner Pat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate DRS (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    final body = calls.single.data as Map<String, dynamic>;
    expect(body['deliveryUserId'], 'u9');
    expect(body['shipmentIds'], ['s1', 's2']);
    expect(find.text('DRS-77'), findsOneWidget);
    expect(find.text('Not at this branch'), findsOneWidget);
  });

  group('new DRS hired vehicle', () {
    Future<({List<RequestOptions> hired, List<RequestOptions> drs})> open(
      WidgetTester tester, {
      List<String> extra = const ['VEHICLE_CREATE'],
      bool numberTaken = false,
    }) async {
      final hired = <RequestOptions>[];
      final drs = <RequestOptions>[];
      final container = await pumpSignedInApp(tester, permissions: [..._perms, ...extra], (r) async {
        switch (r.path) {
          case '/api/v1/shipments':
            return (
              status: 200,
              body: ok({
                'content': [
                  {'id': 's1', 'shipmentNumber': 'B1', 'trackingNumber': 'AWB1', 'status': 'IN_SCAN'},
                ],
              }),
            );
          case '/api/v1/users':
            return (
              status: 200,
              body: ok({
                'content': [
                  {'id': 'u9', 'displayName': 'Partner Pat'},
                ],
              }),
            );
          case '/api/v1/vehicles':
            return (
              status: 200,
              body: ok([
                {'id': 'v1', 'vehicleNumber': 'MH12AB1234'},
              ]),
            );
          case '/api/v1/vehicles/hired':
            if (numberTaken) return (status: 422, body: errorBody('Vehicle number MH14ZZ9999 is already in use.'));
            hired.add(r);
            return (status: 200, body: ok({'id': 'v9', 'vehicleNumber': 'MH14ZZ9999', 'hired': true}));
          case '/api/v1/shipment-movement/out-for-delivery':
            drs.add(r);
            return (
              status: 200,
              body: ok({'drsNumber': 'DRS-78', 'successCount': 1, 'failureCount': 0, 'results': []}),
            );
          default:
            return (status: 200, body: ok(null));
        }
      });
      unawaited(container.read(routerProvider).push('/drs/new'));
      await tester.pumpAndSettle();
      return (hired: hired, drs: drs);
    }

    Future<void> tap(WidgetTester tester, String text) async {
      await tester.ensureVisible(find.text(text).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    Future<void> pickPartnerAndShipment(WidgetTester tester) async {
      await tap(tester, 'Pick delivery partner');
      await tap(tester, 'Partner Pat');
      await tap(tester, 'Select all');
    }

    testWidgets('added, selected, and sent with its charge', (tester) async {
      final r = await open(tester);
      await pickPartnerAndShipment(tester);
      await tap(tester, 'Add hired vehicle (vehicle no.)');
      await tester.enterText(find.byKey(const ValueKey('new-vehicle-number')), 'mh14 zz 9999');
      await tap(tester, 'Save vehicle');

      expect((r.hired.single.data as Map)['vehicleNumber'], 'MH14ZZ9999');
      expect(find.text('MH14ZZ9999 — Hired'), findsOneWidget, reason: 'selected right away');
      await tester.enterText(find.byKey(const ValueKey('hire-charge')), '1500');
      // The "added" message sits over the Generate button until it closes by itself.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tap(tester, 'Generate DRS (1)');
      await tap(tester, 'Generate');

      final body = r.drs.single.data as Map;
      expect(body['vehicleId'], 'v9');
      expect(body['hireCharge'], 1500);
    });

    testWidgets('changing to an own vehicle drops the charge', (tester) async {
      final r = await open(tester);
      await pickPartnerAndShipment(tester);
      await tap(tester, 'Add hired vehicle (vehicle no.)');
      await tester.enterText(find.byKey(const ValueKey('new-vehicle-number')), 'MH14ZZ9999');
      await tap(tester, 'Save vehicle');
      await tester.enterText(find.byKey(const ValueKey('hire-charge')), '1500');
      // The "added" message sits over the Generate button until it closes by itself.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tap(tester, 'MH14ZZ9999 — Hired');
      await tap(tester, 'MH12AB1234');
      expect(find.byKey(const ValueKey('hire-charge')), findsNothing);
      await tap(tester, 'Generate DRS (1)');
      await tap(tester, 'Generate');

      final body = r.drs.single.data as Map;
      expect(body['vehicleId'], 'v1');
      expect(body['hireCharge'], isNull);
    });

    testWidgets('a vehicle typed but not saved stops the DRS', (tester) async {
      final r = await open(tester);
      await pickPartnerAndShipment(tester);
      await tap(tester, 'Add hired vehicle (vehicle no.)');
      await tester.enterText(find.byKey(const ValueKey('new-vehicle-number')), 'MH14ZZ9999');
      await tap(tester, 'Generate DRS (1)');
      expect(find.textContaining('Save the hired vehicle first'), findsOneWidget);
      expect(find.text('Generate DRS?'), findsNothing);
      expect(r.drs, isEmpty);
    });

    testWidgets('a number already in use shows the server message and keeps the form', (tester) async {
      await open(tester, numberTaken: true);
      await tap(tester, 'Add hired vehicle (vehicle no.)');
      await tester.enterText(find.byKey(const ValueKey('new-vehicle-number')), 'MH14ZZ9999');
      await tap(tester, 'Save vehicle');
      expect(find.textContaining('already in use'), findsOneWidget);
      expect(find.byKey(const ValueKey('new-vehicle-number')), findsOneWidget);
    });

    testWidgets('a clear Add hired vehicle button opens the vehicle no. field', (tester) async {
      await open(tester);
      await pickPartnerAndShipment(tester);
      final button = find.widgetWithText(OutlinedButton, 'Add hired vehicle (vehicle no.)');
      expect(button, findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Hired Vehicle'), findsNothing, reason: 'no plain red link any more');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      expect(find.widgetWithText(TextField, 'Vehicle no. *'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Vehicle no. *'), findsOneWidget);
    });

    testWidgets('no link without permission', (tester) async {
      await open(tester, extra: const []);
      expect(find.text('Add hired vehicle (vehicle no.)'), findsNothing);
    });
  });

  testWidgets('run view: status tabs and COD amount from the server rows', (tester) async {
    final container = await pumpSignedInApp(tester, permissions: _perms, (r) async {
      return switch (r.path) {
        '/api/v1/shipment-movement/drs/detail' => (
          status: 200,
          body: ok({
            'drsNumber': 'DRS-77',
            'shipments': [
              {
                'shipmentId': 's1',
                'trackingNumber': 'AWB1',
                'status': 'OUT_FOR_DELIVERY',
                'receiverName': 'Ravi',
                'receiverAddress': 'MG Road',
                'receiverContact': '9123456780',
                'paymentModeId': 'cod',
                'netAmount': 250,
              },
              {'shipmentId': 's2', 'trackingNumber': 'AWB2', 'status': 'DELIVERED', 'receiverName': 'Asha'},
              {'shipmentId': 's3', 'trackingNumber': 'AWB3', 'status': 'IN_SCAN', 'receiverName': 'Kiran'},
            ],
          }),
        ),
        '/api/v1/master/payment-modes' => (status: 200, body: _paymentModes),
        _ => (status: 200, body: ok(null)),
      };
    });
    unawaited(container.read(routerProvider).push('/drs/run?user=u9&branch=branch-1&date=2026-10-23'));
    await tester.pumpAndSettle();

    expect(find.text('DRS-77'), findsOneWidget);
    expect(find.text('Pending (1)'), findsOneWidget);
    expect(find.text('Delivered (1)'), findsOneWidget);
    expect(find.text('Not delivered (1)'), findsOneWidget);
    expect(find.text('Collect ₹250.00 (COD)'), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('Could not deliver'), findsNothing, reason: 'needs DELIVERY_DELIVER or DELIVERY_UPLOAD');
  });

  test('run summary reads failedCount', () {
    final run = DrsRun.fromJson({
      'deliveryUserId': 'u9',
      'deliveryBranchId': 'b1',
      'runDate': '2026-10-23',
      'shipmentCount': 5,
      'deliveredCount': 2,
      'pendingCount': 1,
      'failedCount': 2,
    });
    expect(run.failedCount, 2);
    expect(DrsRun.fromJson({'deliveryUserId': 'u', 'deliveryBranchId': 'b', 'runDate': '2026-10-23'}).failedCount, 0);
  });

  testWidgets('run view: failed delivery from an out-for-delivery row, then reloads', (tester) async {
    var status = 'OUT_FOR_DELIVERY';
    final fails = <RequestOptions>[];
    final container = await pumpSignedInApp(tester, permissions: [..._perms, 'DELIVERY_DELIVER', 'DELIVERY_UPLOAD'], (
      r,
    ) async {
      return switch (r.path) {
        '/api/v1/shipment-movement/drs/detail' => (
          status: 200,
          body: ok({
            'drsNumber': 'DRS-77',
            'shipments': [
              {'shipmentId': 's1', 'trackingNumber': 'AWB1', 'status': status, 'receiverName': 'Ravi'},
              {'shipmentId': 's2', 'trackingNumber': 'AWB2', 'status': 'DELIVERED', 'receiverName': 'Asha'},
            ],
          }),
        ),
        '/api/v1/shipments/s1/delivery-attempts' => (status: 200, body: ok(<Object>[])),
        '/api/v1/shipment-movement/s1/delivery-failed' => () {
          fails.add(r);
          status = 'IN_SCAN';
          return (
            status: 200,
            body: ok({'attemptNo': 1, 'maxAttempts': 3, 'reason': 'ADDRESS_NOT_FOUND', 'outcome': 'RETRY'}),
          );
        }(),
        '/api/v1/master/payment-modes' => (status: 200, body: _paymentModes),
        _ => (status: 200, body: ok(null)),
      };
    });
    unawaited(container.read(routerProvider).push('/drs/run?user=u9&branch=branch-1&date=2026-10-23'));
    await tester.pumpAndSettle();
    expect(find.text('Upload POD & Deliver'), findsOneWidget);

    expect(find.text('Could not deliver'), findsOneWidget, reason: 'only on the out-for-delivery row');
    await tester.tap(find.text('Could not deliver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Address not found'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record'));
    await tester.pumpAndSettle();

    expect(fails.single.data, {'reason': 'ADDRESS_NOT_FOUND', 'remarks': null});
    expect(find.text('Attempt 1 of 3 recorded'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Pending (0)'), findsOneWidget, reason: 'run reloaded from the server');
    expect(find.text('Could not deliver'), findsNothing);
  });
}
