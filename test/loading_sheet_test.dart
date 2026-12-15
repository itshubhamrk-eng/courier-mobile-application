import 'dart:async';

import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/core/storage/secure_store.dart';
import 'package:branch_ops/features/loading_sheet/data/loading_sheet_repository.dart';
import 'package:branch_ops/features/loading_sheet/presentation/manifest_scan_widgets.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

ShipmentSummary _s({
  String status = 'BOOKED',
  String? at = 'branch-1',
  String? next,
  String? delivery,
  String? manifestId,
}) => ShipmentSummary(
  id: 'x',
  shipmentNumber: 'S',
  trackingNumber: 'A',
  status: status,
  currentLocationId: at,
  nextLocationId: next,
  deliveryBranchId: delivery,
  manifestId: manifestId,
);

Map<String, dynamic> _shipmentJson(String id, String awb, {int pkg = 1, num weight = 5}) => {
  'id': id,
  'shipmentNumber': 'BK-$id',
  'trackingNumber': awb,
  'status': 'BOOKED',
  'currentLocationId': 'branch-1',
  'numberOfPackages': pkg,
  'chargeableWeight': weight,
  'fromCity': 'Pune',
  'toCity': 'Satara',
};

void main() {
  group('eligibility check after scan', () {
    const b = 'branch-1';
    test('unrouted booked shipment at this branch can go to a hub', () {
      expect(loadingIneligibility(_s(), branchId: b, mode: LoadingMode.hub), isNull);
    });
    test('already on a sheet', () {
      expect(
        loadingIneligibility(
          _s(status: 'MANIFEST_CREATED', manifestId: 'm1'),
          branchId: b,
          mode: LoadingMode.hub,
        ),
        'Already on a manifest.',
      );
    });
    test('at another branch', () {
      expect(
        loadingIneligibility(
          _s(at: 'other'),
          branchId: b,
          mode: LoadingMode.branch,
        ),
        'Not at your branch.',
      );
    });
    test('routed shipment must use next stop, and match it', () {
      expect(
        loadingIneligibility(
          _s(next: 'b9'),
          branchId: b,
          mode: LoadingMode.hub,
        ),
        contains('Next stop'),
      );
      expect(
        loadingIneligibility(
          _s(next: 'b9'),
          branchId: b,
          mode: LoadingMode.nextStop,
          destinationId: 'b9',
        ),
        isNull,
      );
      expect(
        loadingIneligibility(
          _s(next: 'b9'),
          branchId: b,
          mode: LoadingMode.nextStop,
          destinationId: 'b7',
        ),
        'Headed to a different branch.',
      );
    });
  });

  group('requests', () {
    late FakeAdapter adapter;
    late LoadingSheetRepository repo;
    setUp(() {
      adapter = FakeAdapter(
        (r) async => (
          status: 200,
          body: ok(
            r.method == 'POST' ? {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED'} : {'content': <Object>[]},
          ),
        ),
      );
      repo = LoadingSheetRepository(
        ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = adapter),
      );
    });

    test('hub and branch modes ask only for unrouted shipments at this branch', () async {
      await repo.eligible(branchId: 'branch-1', mode: LoadingMode.hub);
      final q = adapter.requests.single.queryParameters;
      expect(q['currentLocationId'], 'branch-1');
      expect(q['unassignedDeliveryBranch'], true);
      expect(q['status'], ['BOOKED', 'READY_FOR_MANIFEST']);
    });

    test('next-stop mode filters by the next location', () async {
      await repo.eligible(branchId: 'hub-1', mode: LoadingMode.nextStop, nextLocationId: 'b9');
      final q = adapter.requests.single.queryParameters;
      expect(q['nextLocationId'], 'b9');
      expect(q.containsKey('unassignedDeliveryBranch'), isFalse);
    });

    test('create sends out scanned ids only when there are some, and reads the count', () async {
      await repo.create(
        branchId: 'branch-1',
        destinationId: 'hub-1',
        mode: LoadingMode.hub,
        shipmentIds: ['s1', 's2'],
        outScannedShipmentIds: ['s1'],
      );
      await repo.create(branchId: 'branch-1', destinationId: 'hub-1', mode: LoadingMode.hub, shipmentIds: ['s1']);
      expect((adapter.requests[0].data as Map)['outScannedShipmentIds'], ['s1']);
      expect((adapter.requests[1].data as Map).containsKey('outScannedShipmentIds'), isFalse);
      expect(LoadingSheet.fromJson({'id': 'm', 'outScannedCount': 2}).outScannedCount, 2);
      expect(LoadingSheet.fromJson({'id': 'm'}).outScannedCount, isNull);
    });

    test('create marks hub transfers', () async {
      await repo.create(branchId: 'branch-1', destinationId: 'hub-1', mode: LoadingMode.hub, shipmentIds: ['s1']);
      final body = adapter.requests.single.data as Map<String, dynamic>;
      expect(body['hubTransfer'], true);
      expect(body['deliveryMode'], 'BRANCH_DELIVERY');
      expect(body['shipmentIds'], ['s1']);
    });
  });

  testWidgets('new sheet: assigned hub preselected, scan adds, totals, create once', (tester) async {
    final creates = <RequestOptions>[];
    final container = await pumpSignedInApp(tester, (r) async {
      switch (r.path) {
        case '/api/v1/branches/directory':
          return (
            status: 200,
            body: ok({
              'content': [
                {
                  'id': 'branch-1',
                  'branchCode': 'PUN',
                  'branchName': 'Pune',
                  'branchType': 'BRANCH',
                  'assignedHubId': 'hub-1',
                },
                {'id': 'hub-1', 'branchCode': 'HUB', 'branchName': 'Central Hub', 'branchType': 'HUB'},
              ],
            }),
          );
        case '/api/v1/shipments':
          return (
            status: 200,
            body: ok({
              'content': [
                _shipmentJson('s1', 'AWB1', pkg: 2, weight: 10),
                _shipmentJson('s2', 'AWB2', pkg: 1, weight: 4.5),
              ],
            }),
          );
        case '/api/v1/shipments/track/AWB9':
          return (status: 200, body: ok({..._shipmentJson('s9', 'AWB9'), 'currentLocationId': 'elsewhere'}));
        case '/api/v1/manifests' when r.method == 'POST':
          creates.add(r);
          return (
            status: 201,
            body: ok({'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'shipmentCount': 2}),
          );
        case '/api/v1/manifests/m1':
          return (
            status: 200,
            body: ok({'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'shipmentCount': 2}),
          );
        case '/api/v1/manifests/m1/shipments':
          return (status: 200, body: ok([_shipmentJson('s1', 'AWB1'), _shipmentJson('s2', 'AWB2')]));
        default:
          return (status: 200, body: ok(null));
      }
    });
    unawaited(container.read(routerProvider).push('/loading-sheets/new'));
    await tester.pumpAndSettle();

    expect(find.text('Central Hub'), findsOneWidget, reason: 'assigned hub preselected');
    expect(find.text('Eligible shipments (2)'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Scan or type shipment no. to add'), 'AWB2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('BK-s2 added.'), findsOneWidget);
    expect(find.text('4.5 kg'), findsWidgets);

    await tester.enterText(find.widgetWithText(TextField, 'Scan or type shipment no. to add'), 'AWB9');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('AWB9 cannot be loaded: Not at your branch.'), findsOneWidget);

    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('14.5 kg'), findsOneWidget, reason: 'total weight of both');

    // Let the message snackbar (it floats over the action bar) time out first.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create manifest'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(creates, hasLength(1));
    expect((creates.single.data as Map)['shipmentIds'], ['s1', 's2']);
    expect(find.text('LS-1'), findsWidgets, reason: 'opens the new sheet');
    expect(find.text('Finalize Manifest'), findsOneWidget);
  });

  group('scan on manifest create', () {
    const outScan = ['HUB_OUT_SCAN'];
    const exception = ['HUB_OUT_SCAN', 'HUB_EXCEPTION_MANAGE'];
    const base = ['DASHBOARD_READ', 'SHIPMENT_READ', 'MANIFEST_CREATE', 'MANIFEST_READ'];

    Future<({List<RequestOptions> creates, List<RequestOptions> shorts})> open(
      WidgetTester tester, {
      required List<String> extra,
      required List<String> codes,
      Map<String, dynamic>? created,
      bool everyPiece = false,
      List<Map<String, dynamic>>? shipments,
      // 0 = saved, 1 = definite failure, 2 = timeout; indexed by raise call number.
      int Function(int call)? shortOutcome,
      Completer<void>? hold,
      bool createTimesOut = false,
    }) async {
      final creates = <RequestOptions>[];
      final shorts = <RequestOptions>[];
      final container = await pumpSignedInApp(
        tester,
        (r) async {
          switch (r.path) {
            case '/api/v1/branches/directory':
              return (
                status: 200,
                body: ok({
                  'content': [
                    {
                      'id': 'branch-1',
                      'branchCode': 'PUN',
                      'branchName': 'Pune',
                      'branchType': 'BRANCH',
                      'assignedHubId': 'hub-1',
                    },
                    {'id': 'hub-1', 'branchCode': 'HUB', 'branchName': 'Central Hub', 'branchType': 'HUB'},
                  ],
                }),
              );
            case '/api/v1/shipments':
              if (hold != null) await hold.future;
              return (
                status: 200,
                body: ok({
                  'content': shipments ?? [_shipmentJson('s1', 'AWB1'), _shipmentJson('s2', 'AWB2')],
                }),
              );
            case '/api/v1/manifests' when r.method == 'POST':
              creates.add(r);
              if (createTimesOut) throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
              return (
                status: 201,
                body: ok(created ?? {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'outScannedCount': 1}),
              );
            case '/api/v1/hub-operations/exceptions':
              final outcome = shortOutcome?.call(shorts.length) ?? 0;
              shorts.add(r);
              if (outcome == 2) throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
              if (outcome == 1) return (status: 409, body: errorBody('Nope'));
              return (status: 200, body: ok(null));
            default:
              return (status: 200, body: ok(null));
          }
        },
        permissions: [...base, ...extra],
        overrides: [
          manifestScannerProvider.overrideWithValue((context, {required title, required onCode}) async {
            for (final c in codes) {
              onCode(c);
            }
          }),
        ],
      );
      if (everyPiece) {
        await container.read(secureStoreProvider).writeValue(everyPieceKey, '1');
      }
      unawaited(container.read(routerProvider).push('/loading-sheets/new'));
      if (hold != null) {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      } else {
        await tester.pumpAndSettle();
      }
      return (creates: creates, shorts: shorts);
    }

    /// The success animation keeps running behind a dialog, so settle by time, not by idle.
    Future<void> settleWithDialog(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> scanAndCreate(WidgetTester tester, {List<String> tick = const []}) async {
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      for (final t in tick) {
        await tester.tap(find.text(t));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Create manifest'));
      await tester.pumpAndSettle();
    }

    testWidgets('scanned shipment is out scanned, hand-ticked one is only loaded', (tester) async {
      final r = await open(tester, extra: outScan, codes: ['AWB1']);
      await scanAndCreate(tester, tick: ['BK-s2']);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      final body = r.creates.single.data as Map;
      expect(body['outScannedShipmentIds'], ['s1']);
      expect(body['shipmentIds'], ['s1', 's2']);
    });

    testWidgets('without HUB_OUT_SCAN nothing is sent as out scanned', (tester) async {
      final r = await open(tester, extra: const [], codes: ['AWB1']);
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      final body = r.creates.single.data as Map;
      expect((body).containsKey('outScannedShipmentIds'), isFalse);
      expect(body['shipmentIds'], ['s1']);
    });

    testWidgets('warns when the server did not record the out scan', (tester) async {
      await open(
        tester,
        extra: outScan,
        codes: ['AWB1'],
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED'},
      );
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      expect(find.text('The out scan was not recorded. Out scan these shipments in Quick Scan.'), findsOneWidget);
    });

    testWidgets('warns when the server recorded fewer out scans than sent', (tester) async {
      await open(
        tester,
        extra: outScan,
        codes: ['AWB1'],
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'outScannedCount': 0},
      );
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      expect(find.text('The out scan was not recorded. Out scan these shipments in Quick Scan.'), findsOneWidget);
    });

    testWidgets('unticking a scanned row forgets it so a rescan ticks it again', (tester) async {
      await open(tester, extra: outScan, codes: ['AWB1']);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Scanned'), findsOneWidget);
      await tester.tap(find.text('BK-s1'));
      await tester.pumpAndSettle();
      expect(find.text('Scanned'), findsNothing);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Scanned'), findsOneWidget);
    });

    final shortShipments = [_shipmentJson('s1', 'AWB1', pkg: 3), _shipmentJson('s2', 'AWB2')];

    testWidgets('every piece: short shipment with exception permission is out scanned with a note', (tester) async {
      final r = await open(
        tester,
        extra: exception,
        codes: ['AWB1-001'],
        everyPiece: true,
        shipments: shortShipments,
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'outScannedCount': 1},
      );
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      expect(find.text('Short shipment out scan'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'damaged');
      await tester.tap(find.text('Out Scan short'));
      await settleWithDialog(tester);
      expect((r.creates.single.data as Map)['outScannedShipmentIds'], ['s1']);
      expect(r.shorts, hasLength(1));
      final b = r.shorts.single.data as Map;
      expect(b['shipmentId'], 's1');
      expect(b['remarks'], contains('1 of 3'));
      expect(b['remarks'], contains('damaged'));
    });

    testWidgets('every piece: short shipment without exception permission is loaded without out scan', (tester) async {
      final r = await open(
        tester,
        extra: outScan,
        codes: ['AWB1-001', 'AWB2'],
        everyPiece: true,
        shipments: shortShipments,
      );
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      expect((r.creates.single.data as Map)['outScannedShipmentIds'], ['s2']);
      expect(r.shorts, isEmpty);
      expect(find.text('Not all pieces scanned: BK-s1 goes on the manifest without out scan.'), findsOneWidget);
    });

    Future<void> createShort(WidgetTester tester) async {
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      await tester.enterText(find.byType(TextField).last, 'damaged');
      await tester.tap(find.text('Out Scan short'));
      await settleWithDialog(tester);
    }

    final created1 = <String, dynamic>{'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'outScannedCount': 1};

    testWidgets('failed short note: dialog lists the shipment no. and Retry raises it again', (tester) async {
      final r = await open(
        tester,
        extra: exception,
        codes: ['AWB1-001'],
        everyPiece: true,
        shipments: shortShipments,
        created: created1,
        shortOutcome: (call) => call == 0 ? 1 : 0,
      );
      await createShort(tester);
      expect(find.text('Short note not saved'), findsOneWidget);
      expect(find.textContaining('BK-s1'), findsWidgets);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('Quick Scan'), findsNothing);
      await tester.tap(find.text('Retry'));
      await settleWithDialog(tester);
      expect(r.shorts, hasLength(2));
      expect((r.shorts.last.data as Map)['shipmentId'], 's1');
      expect(find.text('Short note not saved'), findsNothing);
    });

    testWidgets('short note with unknown outcome: no Retry, says to check the shipment', (tester) async {
      final r = await open(
        tester,
        extra: exception,
        codes: ['AWB1-001'],
        everyPiece: true,
        shipments: shortShipments,
        created: created1,
        shortOutcome: (_) => 2,
      );
      await createShort(tester);
      expect(find.text('Short note not saved'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('Check the shipment before raising it again'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(r.shorts, hasLength(1));
    });

    testWidgets('lost create answer with shorts points to Open manifests and the web console', (tester) async {
      final r = await open(
        tester,
        extra: exception,
        codes: ['AWB1-001'],
        everyPiece: true,
        shipments: shortShipments,
        createTimesOut: true,
      );
      await createShort(tester);
      expect(r.creates, hasLength(1));
      expect(find.text('Not confirmed'), findsOneWidget);
      expect(find.textContaining('web console'), findsOneWidget);
      expect(find.textContaining('Hub Operations > Exceptions'), findsOneWidget);
      expect(find.textContaining('Quick Scan'), findsNothing);
      expect(r.shorts, isEmpty);
    });

    testWidgets('old server with shorts: no short note raised, folded into the warning dialog', (tester) async {
      final r = await open(
        tester,
        extra: exception,
        codes: ['AWB1-001'],
        everyPiece: true,
        shipments: shortShipments,
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED'},
      );
      await createShort(tester);
      expect(r.shorts, isEmpty);
      expect(find.text('The out scan was not recorded. Out scan these shipments in Quick Scan.'), findsOneWidget);
      expect(find.textContaining('Short shipments (BK-s1)'), findsOneWidget);
      expect(find.text('Short note not saved'), findsNothing);
    });

    testWidgets('not-recorded warning stays until closed', (tester) async {
      await open(
        tester,
        extra: outScan,
        codes: ['AWB1'],
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED'},
      );
      await scanAndCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      expect(find.text('The out scan was not recorded. Out scan these shipments in Quick Scan.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await settleWithDialog(tester);
      expect(find.text('The out scan was not recorded. Out scan these shipments in Quick Scan.'), findsNothing);
    });

    testWidgets('remembered every-piece is ignored without HUB_OUT_SCAN', (tester) async {
      await open(tester, extra: const [], codes: ['AWB1'], everyPiece: true, shipments: shortShipments);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Scanned'), findsOneWidget);
    });

    testWidgets('camera scan button is disabled while the eligible list loads', (tester) async {
      final hold = Completer<void>();
      await open(tester, extra: outScan, codes: ['AWB1'], hold: hold);
      expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.camera_alt_outlined)).onPressed, isNull);
      hold.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.camera_alt_outlined)).onPressed,
        isNotNull,
      );
    });
  });
}
