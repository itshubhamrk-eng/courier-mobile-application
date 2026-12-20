import 'dart:async';

import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/features/thc/data/thc_repository.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/scan_tones.dart';

Map<String, dynamic> _sheet({String status = 'CREATED', String from = 'branch-1', Map<String, dynamic>? extra}) => {
  'id': 'm1',
  'manifestNumber': 'LS-1',
  'status': status,
  'bookingBranchId': from,
  'deliveryBranchId': 'b2',
  'shipmentCount': 2,
  'totalPackages': 3,
  'totalWeight': 14.5,
  'vehicleId': status == 'CREATED' ? null : 'v1',
  'driverUserId': status == 'CREATED' ? null : 'u1',
  ...?extra,
};

Map<String, dynamic> _ship(String id, String awb, {int? packages}) => {
  'id': id,
  'shipmentNumber': 'BK-$id',
  'trackingNumber': awb,
  'status': 'MANIFEST_CREATED',
  'numberOfPackages': ?packages,
};

void main() {
  test('dispatch sends the trip fields and UTC departure time', () async {
    final adapter = FakeAdapter(
      (r) async => (status: 200, body: ok({'manifestId': 'm1', 'manifestNumber': 'LS-1', 'status': 'DISPATCHED'})),
    );
    final repo = ThcRepository(ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = adapter));

    final r = await repo.dispatch(
      manifestId: 'm1',
      vehicleId: 'v1',
      driverUserId: 'u1',
      driverName: 'Driver Dev',
      driverMobile: '9000000001',
      departureTime: DateTime.utc(2026, 10, 24, 9, 30),
      fuelCost: 500,
    );

    final body = adapter.requests.single.data as Map<String, dynamic>;
    expect(adapter.requests.single.path, '/api/v1/shipment-movement/dispatch');
    expect(body['departureTime'], '2026-10-24T09:30:00.000Z');
    expect(body['fuelCost'], 500);
    expect(body['driverName'], 'Driver Dev');
    expect(body['driverMobile'], '9000000001');
    expect(body['tollAmount'], isNull);
    expect(r.number, 'LS-1', reason: 'Manifest No is the manifest number');
  });

  Future<List<RequestOptions>> run(
    WidgetTester tester, {
    String sheetStatus = 'CREATED',
    bool fromHub = false,
    bool timeout = false,
    Map<String, dynamic>? sheetExtra,
    bool useSavedDriver = false,
    bool alreadyOutScanned = false,
    // Packages of shipment s1; above 1 each package label must be scanned out.
    int s1Packages = 1,
    List<String> scans = const ['AWB1', 'AWB2'],
    List<RequestOptions>? outScanLog,
  }) async {
    final dispatches = <RequestOptions>[];
    final outScans = outScanLog ?? <RequestOptions>[];
    var dispatched = false;
    final container = await pumpSignedInApp(tester, (r) async {
      switch (r.path) {
        case '/api/v1/branches/directory':
          return (
            status: 200,
            body: ok({
              'content': [
                {'id': 'branch-1', 'branchCode': 'PUN', 'branchName': 'Pune', 'branchType': fromHub ? 'HUB' : 'BRANCH'},
                {'id': 'b2', 'branchCode': 'SAT', 'branchName': 'Satara', 'branchType': 'BRANCH'},
              ],
            }),
          );
        case '/api/v1/manifests/m1':
          return (status: 200, body: ok(_sheet(status: dispatched ? 'DISPATCHED' : sheetStatus, extra: sheetExtra)));
        case '/api/v1/manifests/m1/shipments':
          return (status: 200, body: ok([_ship('s1', 'AWB1', packages: s1Packages), _ship('s2', 'AWB2')]));
        case '/api/v1/vehicles':
          return (
            status: 200,
            body: ok([
              {'id': 'v1', 'vehicleNumber': 'MH12AB1234', 'vehicleType': 'TRUCK'},
            ]),
          );
        case '/api/v1/users':
          return (
            status: 200,
            body: ok({
              'content': [
                {'id': 'u1', 'displayName': 'Driver Dev', 'mobile': '9000000001', 'branchId': 'branch-1'},
              ],
            }),
          );
        case '/api/v1/hub-operations/out-scan':
          outScans.add(r);
          final awb = ((r.data as Map)['trackingNumbers'] as List).single;
          return (
            status: 200,
            body: ok([
              alreadyOutScanned
                  ? {'reference': awb, 'success': false, 'message': 'Already out-scanned.'}
                  : {'reference': awb, 'success': true},
            ]),
          );
        case '/api/v1/shipment-movement/dispatch':
          dispatches.add(r);
          dispatched = true;
          if (timeout) throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
          return (
            status: 200,
            body: ok({
              'manifestId': 'm1',
              'manifestNumber': 'LS-1',
              'status': 'DISPATCHED',
              'vehicleId': 'v1',
              'driverUserId': (r.data as Map)['driverUserId'],
              'driverName': (r.data as Map)['driverName'],
              'driverMobile': (r.data as Map)['driverMobile'],
              'shipmentCount': 2,
            }),
          );
        default:
          return (status: 200, body: ok(null));
      }
    });
    unawaited(container.read(routerProvider).push('/thc?manifestId=m1'));
    await tester.pumpAndSettle();
    if (sheetStatus != 'CREATED') return dispatches;

    if (fromHub) {
      expect(find.text('0 of 2 scanned on this phone'), findsOneWidget);
      for (final awb in scans) {
        await tester.enterText(find.widgetWithText(TextField, 'Scan or type shipment no.'), awb);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      expect(find.text('2 of 2 scanned on this phone'), findsOneWidget);
      expect(scanTones.played.where((ok) => ok), hasLength(scans.length - (s1Packages > 1 ? 1 : 0)));
      expect(outScans, hasLength(s1Packages + 1));
      expect((outScans.first.data as Map)['hubBranchId'], 'branch-1');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    } else {
      expect(find.textContaining('Out Scan'), findsNothing);
    }

    if (!useSavedDriver) {
      await tester.tap(find.text('Vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MH12AB1234 · truck').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Pick from staff'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Driver Dev'));
      await tester.pumpAndSettle();
    }

    // The app bar title says "Generate THC" too; target the button by its icon.
    final button = find.byIcon(Icons.receipt_long_outlined);
    await tester.dragUntilVisible(button, find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate'));
    await tester.pumpAndSettle();
    return dispatches;
  }

  testWidgets('branch sheet: pick vehicle and driver, generate once, show THC', (tester) async {
    final dispatches = await run(tester);
    expect(dispatches, hasLength(1));
    final body = dispatches.single.data as Map;
    expect(body['vehicleId'], 'v1');
    expect(body['driverUserId'], 'u1');
    expect(body['driverName'], 'Driver Dev', reason: 'picking staff fills the typed driver too');
    expect(body['driverMobile'], '9000000001');
    expect(find.text('Manifest finalized'), findsOneWidget);
    expect(find.text('LS-1'), findsWidgets);
  });

  testWidgets('driver and vehicle typed on Manifest Create are used; no staff account needed', (tester) async {
    final dispatches = await run(
      tester,
      sheetExtra: {'vehicleId': 'v1', 'driverName': 'shubham', 'driverMobile': '9767789780'},
      useSavedDriver: true,
    );
    expect(dispatches, hasLength(1));
    expect(find.text('shubham · 9767789780'), findsOneWidget, reason: 'the THC shows the typed driver');
    final body = dispatches.single.data as Map;
    expect(body['vehicleId'], 'v1');
    expect(body['driverName'], 'shubham');
    expect(body['driverMobile'], '9767789780');
    expect(body.containsKey('driverUserId') ? body['driverUserId'] : null, isNull);
    expect(find.text('Manifest finalized'), findsOneWidget);
  });

  testWidgets('hub sheet: out scan each AWB before generating', (tester) async {
    final dispatches = await run(tester, fromHub: true);
    expect(dispatches, hasLength(1));
    expect(find.text('Manifest finalized'), findsOneWidget);
  });

  testWidgets('hub sheet: a multi-package shipment is scanned out label by label', (tester) async {
    final outScans = <RequestOptions>[];
    final dispatches = await run(
      tester,
      fromHub: true,
      s1Packages: 2,
      scans: ['AWB1', 'AWB1-001', 'AWB1-002', 'AWB2'],
      outScanLog: outScans,
    );
    final sent = [for (final r in outScans) ((r.data as Map)['trackingNumbers'] as List).single];
    expect(sent, ['AWB1-001', 'AWB1-002', 'AWB2'], reason: 'the bare AWB names no package and is not sent');
    expect(dispatches, hasLength(1));
  });

  testWidgets('hub sheet: a shipment already out-scanned (earlier visit) counts as scanned', (tester) async {
    final dispatches = await run(tester, fromHub: true, alreadyOutScanned: true);
    expect(dispatches, hasLength(1));
  });

  testWidgets('lost answer: reads the sheet back and shows the THC instead of retrying', (tester) async {
    final dispatches = await run(tester, timeout: true);
    expect(dispatches, hasLength(1));
    expect(find.text('Manifest finalized'), findsOneWidget);
  });

  testWidgets('already dispatched sheet shows its THC, no second form', (tester) async {
    await run(tester, sheetStatus: 'DISPATCHED');
    expect(find.textContaining('already finalized'), findsOneWidget);
    expect(find.byTooltip('Pick from staff'), findsNothing);
  });
}
