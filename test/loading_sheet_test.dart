import 'dart:async';

import 'package:branch_ops/core/storage/secure_store.dart';
import 'package:branch_ops/features/loading_sheet/presentation/manifest_scan_widgets.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:branch_ops/core/widgets/scanner_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'support/fakes.dart';
import 'support/scan_tones.dart';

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
  group('scan on manifest create', () {
    const outScan = ['HUB_OUT_SCAN'];
    final stockQueries = <Map<String, dynamic>>[];
    const exception = ['HUB_OUT_SCAN', 'HUB_EXCEPTION_MANAGE'];
    const base = ['DASHBOARD_READ', 'SHIPMENT_READ', 'MANIFEST_CREATE', 'MANIFEST_READ'];

    Future<
      ({
        List<RequestOptions> creates,
        List<RequestOptions> shorts,
        List<RequestOptions> hired,
        List<RequestOptions> dispatches,
        List<RequestOptions> outScans,
        List<String> calls,
        int Function() loads,
        String Function() location,
      })
    >
    open(
      WidgetTester tester, {
      required List<String> extra,
      List<String> codes = const [],
      List<String> roles = const ['BOOKING_OPERATOR'],
      bool stockFails = false,
      bool Function()? stockFailsWhen,
      List<Map<String, dynamic>> vehicles = const [
        {'id': 'v1', 'vehicleNumber': 'MH12AB1234'},
        {'id': 'v2', 'vehicleNumber': 'MH12XY0001', 'hired': true},
      ],
      Map<String, dynamic>? created,
      // The remembered switch; null = never touched on this phone.
      bool? everyPiece = false,
      List<Map<String, dynamic>>? shipments,
      // 0 = saved, 1 = definite failure, 2 = timeout; indexed by raise call number.
      int Function(int call)? shortOutcome,
      Completer<void>? hold,
      bool createTimesOut = false,
      // HTTP status for the dispatch call; 0 = no answer (timeout).
      int dispatchStatus = 200,
      // PICKUP_DELIVERY_PARTNER for a partner login.
      String branchType = 'BRANCH',
      // Out-scan answer per label; null = success.
      String? Function(String label)? outScanRefusal,
    }) async {
      final dispatches = <RequestOptions>[];
      final outScans = <RequestOptions>[];
      final creates = <RequestOptions>[];
      final shorts = <RequestOptions>[];
      final hired = <RequestOptions>[];
      final calls = <String>[]; // create / dispatch / out-scan, in the order made
      var stockLoads = 0;
      stockQueries.clear();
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
                      'branchType': branchType,
                      'assignedHubId': 'hub-1',
                    },
                    {'id': 'hub-1', 'branchCode': 'HUB', 'branchName': 'Central Hub', 'branchType': 'HUB'},
                    {'id': 'b-9', 'branchCode': 'SAT', 'branchName': 'Satara', 'branchType': 'BRANCH'},
                    {
                      'id': 'v-1',
                      'branchCode': 'VEN',
                      'branchName': 'Speedy Couriers',
                      'branchType': 'PICKUP_DELIVERY_PARTNER',
                    },
                  ],
                }),
              );
            case '/api/v1/shipments':
              stockLoads++;
              stockQueries.add(r.queryParameters);
              if (hold != null) await hold.future;
              if (stockFails || (stockFailsWhen?.call() ?? false)) return (status: 500, body: errorBody('Down'));
              return (
                status: 200,
                body: ok({
                  'content': shipments ?? [_shipmentJson('s1', 'AWB1'), _shipmentJson('s2', 'AWB2')],
                }),
              );
            case '/api/v1/vehicles':
              return (status: 200, body: ok(vehicles));
            case '/api/v1/vehicles/hired':
              hired.add(r);
              return (status: 201, body: ok({'id': 'v9', 'vehicleNumber': 'MH14ZZ9999', 'hired': true}));
            case final p when p.startsWith('/api/v1/shipments/track/'):
              if (p.endsWith('/BK-s7')) {
                return (status: 200, body: ok({..._shipmentJson('s7', 'AWB7'), 'status': 'DISPATCHED'}));
              }
              return (status: 404, body: errorBody('Not found', code: 'NOT_FOUND'));
            case '/api/v1/manifests' when r.method == 'POST':
              creates.add(r);
              calls.add('create');
              if (createTimesOut) throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
              return (
                status: 201,
                body: ok(created ?? {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'outScannedCount': 1}),
              );
            case '/api/v1/shipment-movement/dispatch':
              dispatches.add(r);
              calls.add('dispatch');
              if (dispatchStatus == 0) throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
              if (dispatchStatus != 200) return (status: dispatchStatus, body: errorBody('Out scan pending for AWB1'));
              return (
                status: 200,
                body: ok({'manifestId': 'm1', 'manifestNumber': 'LS-1', 'status': 'DISPATCHED', 'vehicleId': 'v1'}),
              );
            case '/api/v1/hub-operations/out-scan':
              outScans.add(r);
              calls.add('out-scan');
              final labels = ((r.data as Map)['trackingNumbers'] as List).cast<String>();
              return (
                status: 200,
                body: ok([
                  for (final l in labels)
                    {
                      'reference': l,
                      'success': outScanRefusal?.call(l) == null,
                      'message': outScanRefusal?.call(l) ?? 'Out-scanned.',
                    },
                ]),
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
        roles: roles,
        overrides: [
          inlineScannerProvider.overrideWithValue(
            ({required onCode, required onClose}) => _FakeCamera(codes: codes, onCode: onCode, onClose: onClose),
          ),
        ],
      );
      // A tall phone: the details card sits above the shipment rows, which would
      // otherwise start below the fold (pumpSignedInApp sets a 400x900 phone).
      tester.view.physicalSize = const Size(400, 1800);
      if (everyPiece != null) {
        await container.read(secureStoreProvider).writeValue(everyPieceKey, everyPiece ? '1' : '0');
      }
      unawaited(container.read(routerProvider).push('/loading-sheets/new'));
      if (hold != null) {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      } else {
        await tester.pumpAndSettle();
      }
      final router = container.read(routerProvider);
      return (
        creates: creates,
        shorts: shorts,
        hired: hired,
        dispatches: dispatches,
        outScans: outScans,
        calls: calls,
        loads: () => stockLoads,
        location: () {
          // A pushed page is the last match; the list's own uri stays on the page below.
          final routes = router.routerDelegate.currentConfiguration;
          final last = routes.last;
          return (last is ImperativeRouteMatch ? last.matches.uri : routes.uri).toString();
        },
      );
    }

    /// The success animation keeps running behind a dialog, so settle by time, not by idle.
    Future<void> settleWithDialog(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> chooseVehicle(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    Future<void> fillPanel(WidgetTester tester) async {
      // Rows with a package label list are taller: scroll the page list to the form.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('driver-name')),
        300,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('driver-name')));
      await tester.enterText(find.byKey(const ValueKey('driver-name')), 'Ramesh');
      await tester.enterText(find.byKey(const ValueKey('driver-mobile')), '9876543210');
      await chooseVehicle(tester, 'MH12AB1234');
    }

    Future<void> tapCreate(WidgetTester tester) async {
      // Let message snackbars (they float over the action bar) time out first.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-manifest')));
      await tester.pumpAndSettle();
    }

    Future<void> scanAndCreate(WidgetTester tester, {List<String> tick = const []}) async {
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      for (final t in tick) {
        await tester.tap(find.text(t));
        await tester.pumpAndSettle();
      }
      await fillPanel(tester);
      await tapCreate(tester);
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

    testWidgets('hub: labels typed into the scan box (scanner gun) are out scanned', (tester) async {
      final r = await open(
        tester,
        extra: outScan,
        everyPiece: true,
        shipments: [_shipmentJson('s1', 'AWB1', pkg: 2), _shipmentJson('s2', 'AWB2')],
      );
      for (final label in ['AWB1-001', 'AWB1-002']) {
        await tester.ensureVisible(find.byKey(const ValueKey('scan-field')));
        await tester.enterText(find.byKey(const ValueKey('scan-field')), label);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      await fillPanel(tester);
      await tapCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      final body = r.creates.single.data as Map;
      expect(body['shipmentIds'], ['s1']);
      expect(body['outScannedShipmentIds'], ['s1']);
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

    bool everyPieceOn(WidgetTester tester) =>
        tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Scan every piece')).value;

    testWidgets('scan every piece is on until it is switched off', (tester) async {
      await open(tester, extra: outScan, codes: ['AWB1-001'], everyPiece: null, shipments: shortShipments);
      expect(everyPieceOn(tester), isTrue);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Scanned 1 of 3'), findsOneWidget);
      expect(find.byKey(const Key('labels-missing')), findsOneWidget);
    });

    testWidgets('scan every piece switched off stays off', (tester) async {
      await open(tester, extra: outScan, everyPiece: false, shipments: shortShipments);
      expect(everyPieceOn(tester), isFalse);
    });

    testWidgets('every piece: the row lists which package labels are scanned and which are not', (tester) async {
      await open(tester, extra: exception, codes: ['AWB1-001'], everyPiece: true, shipments: shortShipments);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('row-s1'));
      Finder inRow(Key k, String label) => find.descendant(
        of: row,
        matching: find.descendant(of: find.byKey(k), matching: find.text(label)),
      );
      expect(inRow(const Key('labels-scanned'), 'BK-s1-001'), findsOneWidget);
      expect(inRow(const Key('labels-missing'), 'BK-s1-002'), findsOneWidget);
      expect(inRow(const Key('labels-missing'), 'BK-s1-003'), findsOneWidget);
    });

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
      expect(
        (r.creates.single.data as Map).containsKey('outScannedShipmentIds'),
        isFalse,
        reason: 'the create out-scans every package of a listed shipment; only one label was scanned',
      );
      expect((r.outScans.single.data as Map)['trackingNumbers'], ['AWB1-001']);
      expect((r.outScans.single.data as Map)['manifestId'], 'm1');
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
      expect((r.outScans.single.data as Map)['trackingNumbers'], ['AWB1-001']);
      expect(r.shorts, isEmpty);
      expect(
        find.text('BK-s1: 1 of 3 packages out scanned. Out scan the rest on Manifest Finalize before dispatch.'),
        findsOneWidget,
      );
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

    testWidgets('refused label out scan: no short note raised, said in the warning dialog', (tester) async {
      final r = await open(
        tester,
        extra: exception,
        codes: ['AWB1-001'],
        everyPiece: true,
        shipments: shortShipments,
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED'},
        outScanRefusal: (_) => 'Not on this Manifest Creation.',
      );
      await createShort(tester);
      expect(r.outScans, hasLength(1));
      expect(r.shorts, isEmpty);
      expect(
        find.text('BK-s1: out scan not recorded (Not on this Manifest Creation.). Out scan it on Manifest Finalize.'),
        findsOneWidget,
      );
      expect(find.text('Short note not saved'), findsNothing);
    });

    testWidgets('one label of a 3-package shipment: only that label is out scanned, not the shipment', (tester) async {
      final r = await open(
        tester,
        extra: outScan,
        codes: ['AWB1-001', 'AWB2'],
        shipments: shortShipments,
        created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'outScannedCount': 1},
      );
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Scanned 1 of 3'), findsOneWidget, reason: 'hub staff see how far it got');
      await fillPanel(tester);
      await tapCreate(tester);
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      final body = r.creates.single.data as Map;
      expect(body['shipmentIds'], unorderedEquals(['s1', 's2']));
      expect(body['outScannedShipmentIds'], ['s2'], reason: 'only fully scanned shipments go out whole');

      expect((r.outScans.single.data as Map)['trackingNumbers'], ['AWB1-001']);
      expect(
        find.text('BK-s1: 1 of 3 packages out scanned. Out scan the rest on Manifest Finalize before dispatch.'),
        findsOneWidget,
      );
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

    testWidgets('camera is a strip above the list with the last result under it', (tester) async {
      await open(tester, extra: outScan, codes: ['AWB1']);
      expect(find.byKey(const Key('fake-camera')), findsNothing);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      final camera = find.byKey(const Key('fake-camera'));
      expect(camera, findsOneWidget);
      final screen = tester.getSize(find.byType(Scaffold).last).height;
      expect(tester.getSize(camera).height, lessThan(screen * 0.25));
      expect(find.byKey(const Key('scan-result')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('scan-result')), matching: find.textContaining('BK-s1')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('scan-field')), findsOneWidget, reason: 'typed entry stays available');
      expect(scanTones.played, [true], reason: 'camera scan beeps');

      await tester.enterText(find.byKey(const ValueKey('scan-field')), 'BK-s2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const Key('scan-result')), matching: find.text('BK-s2 scanned.')),
        findsOneWidget,
        reason: 'a typed code is a scan too (scanner gun), shown in the same bar',
      );
      expect(
        tester.widget<TextField>(find.byKey(const ValueKey('scan-field'))).focusNode?.hasFocus,
        isTrue,
        reason: 'box stays ready for the next typed code',
      );
      await tester.tap(find.byTooltip('Close camera'));
      await tester.pumpAndSettle();
      expect(camera, findsNothing);
    });

    testWidgets('camera scan button is disabled while the stock list loads', (tester) async {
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

    Map<String, dynamic> routed(String id, String awb, String to) => {
      ..._shipmentJson(id, awb),
      'deliveryBranchId': to,
    };

    testWidgets('opens on the stock list, typing filters, Add ticks and moves to top', (tester) async {
      await open(
        tester,
        extra: const [],
        shipments: [_shipmentJson('s1', 'AWB1'), _shipmentJson('s2', 'AWB2'), _shipmentJson('s3', 'AWB3')],
      );
      expect(find.text('3 waiting'), findsOneWidget);
      expect(find.text('Select shipments first'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('scan-field')), 's3');
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 match'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('BK-s3 added to manifest.'), findsOneWidget);
      expect(scanTones.played, [true]);
      expect(find.text('3 waiting'), findsOneWidget);
      expect(find.text('Create manifest (1)'), findsOneWidget);
      final top = tester.getTopLeft(find.text('BK-s3')).dy;
      expect(top, lessThan(tester.getTopLeft(find.text('BK-s1')).dy), reason: 'picked row moves to the top');
    });

    testWidgets('a code not in stock is looked up and its status explained', (tester) async {
      await open(tester, extra: const []);
      await tester.enterText(find.byKey(const ValueKey('scan-field')), 'BK-s7');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('BK-s7 is dispatched and not waiting here.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('scan-field')), 'NOPE1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('No shipment found for NOPE1.'), findsOneWidget);
      expect(scanTones.played, [false, false], reason: 'not waiting here, then not found');
    });

    testWidgets('create is blocked until driver, contact and vehicle are valid', (tester) async {
      final r = await open(tester, extra: const []);
      await tester.tap(find.text('BK-s1'));
      await tester.pumpAndSettle();
      await tapCreate(tester);
      expect(r.creates, isEmpty);
      expect(find.text('Enter the driver name.'), findsOneWidget);
      expect(find.text('Enter a valid contact no. (7–20 digits).'), findsOneWidget);
      expect(find.text('Choose a vehicle.'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('driver-name')), 'Ramesh');
      await tester.enterText(find.byKey(const ValueKey('driver-mobile')), '12345');
      await chooseVehicle(tester, 'MH12AB1234');
      await tapCreate(tester);
      expect(r.creates, isEmpty, reason: 'contact no. too short');
      expect(find.text('Create'), findsNothing, reason: 'no confirm dialog');
    });

    testWidgets('wrong lane: a shipment routed elsewhere blocks create', (tester) async {
      await open(tester, extra: const [], shipments: [_shipmentJson('s1', 'AWB1'), routed('s2', 'AWB2', 'b-9')]);
      expect(find.text('Next stop: Satara'), findsOneWidget);
      await tester.tap(find.text('BK-s2'));
      await tester.pumpAndSettle();
      expect(find.text('BK-s2 is headed elsewhere. Untick them or choose their next stop.'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('create-manifest'))).onPressed, isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('destination-field')));
      await tester.tap(find.byKey(const ValueKey('destination-field')));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Search hub, branch or vendor'), 'sat');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Satara'));
      await tester.pumpAndSettle();
      expect(find.textContaining('headed elsewhere'), findsNothing);
      expect(find.text('Satara · Branch'), findsOneWidget);
    });

    testWidgets('create posts driver and vehicle once, then reloads the list', (tester) async {
      final r = await open(tester, extra: const []);
      expect(find.text('Central Hub · Hub'), findsOneWidget, reason: 'own hub preselected');
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      await fillPanel(tester);
      await tapCreate(tester);
      await tester.tap(find.text('Create'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Manifest LS-1 created. Dispatch it from Manifest Finalize.'), findsOneWidget);
      await settleWithDialog(tester);
      expect(r.creates, hasLength(1));
      final body = r.creates.single.data as Map;
      expect(body['shipmentIds'], ['s1', 's2']);
      expect(body['deliveryBranchId'], 'hub-1');
      expect(body['hubTransfer'], true);
      expect(body['driverName'], 'Ramesh');
      expect(body['driverMobile'], '9876543210');
      expect(body['vehicleId'], 'v1');
      expect(body.containsKey('hireCharge'), isFalse);
      expect(r.loads(), 2, reason: 'stock reloads after create');
    });

    group('with MANIFEST_DISPATCH', () {
      const dispatch = ['MANIFEST_DISPATCH'];

      testWidgets('Create and dispatch creates, then dispatches with the trip details, then opens the THC', (
        tester,
      ) async {
        final r = await open(tester, extra: dispatch);
        expect(find.text('Manifest & Dispatch'), findsOneWidget, reason: 'screen title');
        await tester.tap(find.text('BK-s1'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tester.ensureVisible(find.text('Trip details (optional)'));
        await tester.tap(find.text('Trip details (optional)'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('trip-fuel')));
        await tester.enterText(find.byKey(const ValueKey('trip-fuel')), '500.75');
        await tester.enterText(find.byKey(const ValueKey('trip-toll')), '120');
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.text('Create and dispatch (1)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('create-dispatch')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create and dispatch'));
        await settleWithDialog(tester);
        expect(r.creates, hasLength(1));
        expect(r.dispatches, hasLength(1));
        final body = r.dispatches.single.data as Map;
        expect(body['manifestId'], 'm1');
        expect(body['vehicleId'], 'v1');
        expect(body['driverName'], 'Ramesh');
        expect(body['driverMobile'], '9876543210');
        expect(body['fuelCost'], 500.75);
        expect(body['tollAmount'], 120);
        expect(body['driverAdvance'], isNull);
        expect(body['departureTime'], isNotNull);
        expect(r.location(), '/thc?manifestId=m1&done=1');
      });

      testWidgets('Save only creates without dispatching', (tester) async {
        final r = await open(tester, extra: dispatch);
        await tester.tap(find.text('BK-s1'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('create-manifest')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('Manifest LS-1 created. Dispatch it from Manifest Finalize.'), findsOneWidget);
        await settleWithDialog(tester);
        expect(r.creates, hasLength(1));
        expect(r.dispatches, isEmpty);
        expect(r.location(), '/loading-sheets/new');
      });

      for (final (name, status, says) in [
        ('refused', 409, 'Out scan pending for AWB1'),
        ('not answered', 0, 'The server did not answer'),
      ]) {
        testWidgets('dispatch $name: manifest kept, dialog opens Manifest Finalize', (tester) async {
          final r = await open(tester, extra: dispatch, dispatchStatus: status);
          await tester.tap(find.text('BK-s1'));
          await tester.pumpAndSettle();
          await fillPanel(tester);
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('create-dispatch')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Create and dispatch'));
          await settleWithDialog(tester);
          expect(r.creates, hasLength(1));
          expect(find.text('Manifest LS-1 created, not dispatched'), findsOneWidget);
          expect(find.textContaining(says), findsOneWidget);
          await tester.tap(find.text('Open Manifest Finalize'));
          await tester.pumpAndSettle();
          expect(r.location(), '/thc?manifestId=m1');
        });
      }
    });

    group('hub Send out: scan every label, then Create & Dispatch', () {
      const hubDispatch = [...exception, 'MANIFEST_DISPATCH'];

      testWidgets('vehicle, driver, departure and charges are on the screen; one Create & Dispatch button', (
        tester,
      ) async {
        // A manager may add a hired vehicle.
        await open(tester, extra: hubDispatch, branchType: 'HUB', roles: const ['BRANCH_MANAGER']);
        expect(find.text('Send out'), findsOneWidget);
        for (final key in ['driver-name', 'driver-mobile', 'trip-fuel', 'trip-toll', 'trip-other', 'trip-advance']) {
          expect(find.byKey(ValueKey(key)), findsOneWidget, reason: '$key shown without opening anything');
        }
        expect(find.byType(DropdownButtonFormField<String>), findsOneWidget, reason: 'vehicle');
        expect(find.text('Add hired vehicle (vehicle no.)'), findsOneWidget);
        expect(find.text('Departure'), findsOneWidget);
        expect(find.byKey(const ValueKey('create-dispatch')), findsOneWidget);
        expect(find.text('Save only, dispatch later'), findsNothing, reason: 'no separate Finalize step');
        expect(find.text('Scan every piece'), findsNothing, reason: 'a hub always scans every label');
      });

      testWidgets('Create & Dispatch sends the scanned labels as out scanned, then dispatches, then opens the THC', (
        tester,
      ) async {
        final r = await open(tester, extra: hubDispatch, branchType: 'HUB', codes: ['AWB1']);
        await tester.tap(find.byTooltip('Scan'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tester.ensureVisible(find.byKey(const ValueKey('trip-fuel')));
        await tester.enterText(find.byKey(const ValueKey('trip-fuel')), '300');
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.text('Create & Dispatch (1)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('create-dispatch')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create & Dispatch'));
        await settleWithDialog(tester);

        // The labels scanned here are the hub out scan the server asks for; dispatch needs no other scan.
        expect(r.calls, ['create', 'dispatch'], reason: 'create first, then dispatch; no separate out scan');
        expect((r.creates.single.data as Map)['outScannedShipmentIds'], ['s1']);
        expect(r.outScans, isEmpty);
        expect(r.shorts, isEmpty);
        final body = r.dispatches.single.data as Map;
        expect([body['manifestId'], body['vehicleId'], body['fuelCost']], ['m1', 'v1', 300]);
        expect(r.location(), '/thc?manifestId=m1&done=1');
      });

      testWidgets('a refused dispatch keeps the manifest, shows the server message and points to Finalize', (
        tester,
      ) async {
        final r = await open(tester, extra: hubDispatch, branchType: 'HUB', dispatchStatus: 422, codes: ['AWB1']);
        await tester.tap(find.byTooltip('Scan'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('create-dispatch')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create & Dispatch'));
        await settleWithDialog(tester);
        expect([r.creates.length, r.dispatches.length], [1, 1]);
        expect(find.text('Manifest LS-1 created, not dispatched'), findsOneWidget);
        expect(find.textContaining('Out scan pending for AWB1'), findsOneWidget, reason: 'the server message');
        await tester.tap(find.text('Open Manifest Finalize'));
        await tester.pumpAndSettle();
        expect(r.location(), '/thc?manifestId=m1');
      });

      testWidgets('a hand-ticked shipment is not sent: scan its labels first', (tester) async {
        final r = await open(tester, extra: hubDispatch, branchType: 'HUB');
        await tester.tap(find.text('BK-s1'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('create-dispatch')));
        await tester.pumpAndSettle();
        expect(find.text('Scan every package first: BK-s1 (0 of 1).'), findsOneWidget);
        expect(r.creates, isEmpty);
        expect(r.dispatches, isEmpty);
      });

      testWidgets('each package label counts: one of two scanned is not enough', (tester) async {
        final r = await open(
          tester,
          extra: hubDispatch,
          branchType: 'HUB',
          codes: ['AWB1-001'],
          shipments: [_shipmentJson('s1', 'AWB1', pkg: 2)],
        );
        await tester.tap(find.byTooltip('Scan'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('create-dispatch')));
        await tester.pumpAndSettle();
        expect(find.text('Scan every package first: BK-s1 (1 of 2).'), findsOneWidget);
        expect(r.creates, isEmpty);
      });
    });

    group('partner login', () {
      const partner = 'PICKUP_DELIVERY_PARTNER';

      testWidgets('rows change only by scanning; no Select all, no every-piece switch', (tester) async {
        await open(tester, extra: const [], branchType: partner, codes: ['AWB1-001']);
        expect(find.text('Central Hub · Hub'), findsOneWidget, reason: 'own hub preselected');
        expect(find.text('Select all'), findsNothing);
        expect(find.text('Scan every piece'), findsNothing);
        await tester.tap(find.text('BK-s1'));
        await tester.pumpAndSettle();
        expect(find.text('Select shipments first'), findsOneWidget, reason: 'a tap does not tick');
        await tester.tap(find.byTooltip('Scan'));
        await tester.pumpAndSettle();
        expect(find.text('Create manifest (1)'), findsOneWidget, reason: 'a scan ticks');
        await tester.tap(find.byTooltip('Close camera'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('BK-s1'));
        await tester.pumpAndSettle();
        expect(find.text('Select shipments first'), findsOneWidget, reason: 'a tap takes a ticked row off');
      });

      testWidgets('every package must be scanned before create; typed labels count', (tester) async {
        final r = await open(
          tester,
          extra: const [],
          branchType: partner,
          codes: ['AWB1-001'],
          shipments: [_shipmentJson('s1', 'AWB1', pkg: 2), _shipmentJson('s2', 'AWB2', pkg: 2)],
        );
        await tester.tap(find.byTooltip('Scan'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close camera'));
        await tester.pumpAndSettle();
        await fillPanel(tester);
        await tapCreate(tester);
        expect(r.creates, isEmpty);
        expect(find.text('Scan every package first: BK-s1 (1 of 2).'), findsOneWidget);
        expect(find.text('Create'), findsNothing, reason: 'no confirm dialog');
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('scan-field')));
        await tester.enterText(find.byKey(const ValueKey('scan-field')), 'BK-s2');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Create manifest (1)'), findsOneWidget, reason: 'a bare shipment no. is not a package scan');
        await tester.enterText(find.byKey(const ValueKey('scan-field')), 'AWB1-002');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tapCreate(tester);
        await tester.tap(find.text('Create'));
        await settleWithDialog(tester);
        expect(r.creates, hasLength(1));
        expect((r.creates.single.data as Map)['shipmentIds'], ['s1']);
      });
    });

    group('pickup to my hub', () {
      Map<String, dynamic> atCustomer(String id, String awb, {int pkg = 1}) => {
        ..._shipmentJson(id, awb, pkg: pkg),
        'currentLocationId': null,
        'bookingBranchId': 'branch-1',
        'bookedAt': 'CUSTOMER',
      };

      testWidgets('hub: lists parcels at the customer and creates with no driver or vehicle', (tester) async {
        final s = await open(
          tester,
          extra: [...outScan, 'MANIFEST_DISPATCH'],
          branchType: 'HUB',
          shipments: [atCustomer('s1', 'AWB1', pkg: 2), _shipmentJson('s2', 'AWB2')],
          created: {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'DISPATCHED', 'pickupToHub': true},
        );
        expect(stockQueries.last['awaitingPickup'], false, reason: 'a normal manifest leaves them out');
        await tester.tap(find.text('Pickup to my hub'));
        await tester.pumpAndSettle();
        final q = stockQueries.last;
        expect(q['awaitingPickup'], true);
        expect(q['bookingBranchId'], 'branch-1');
        expect(q['status'], 'BOOKED');
        expect(find.text('BK-s1'), findsOneWidget);
        expect(find.text('BK-s2'), findsNothing, reason: 'not at a customer, even if the server sends it');
        expect(find.byKey(const ValueKey('create-dispatch')), findsNothing);
        expect(find.text('Scan every piece'), findsNothing);

        await tester.tap(find.text('BK-s1'));
        await tapCreate(tester);
        await tester.tap(find.text('Create').last);
        await settleWithDialog(tester);

        final body = s.creates.single.data as Map<String, dynamic>;
        expect(body['pickupToHub'], true);
        expect(body['bookingBranchId'], 'branch-1');
        expect(body['deliveryBranchId'], 'branch-1');
        expect(body['shipmentIds'], ['s1']);
        expect(body['hubTransfer'], false);
        for (final k in ['driverName', 'driverMobile', 'vehicleId', 'hireCharge', 'outScannedShipmentIds']) {
          expect(body.containsKey(k), isFalse, reason: '$k was not filled');
        }
        expect(s.dispatches, isEmpty, reason: 'the server dispatches it');
        expect(s.outScans, isEmpty);
      });

      testWidgets('a wrong driver number stops it; scanning a label ticks its parcel, no out scan', (tester) async {
        final s = await open(
          tester,
          extra: outScan,
          branchType: 'HUB',
          codes: ['AWB1-001'],
          shipments: [atCustomer('s1', 'AWB1', pkg: 3)],
          everyPiece: true,
        );
        await tester.tap(find.text('Pickup to my hub'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Scan'));
        await tester.pumpAndSettle();
        expect(find.text('Create pickup manifest (1)'), findsOneWidget);
        await tester.enterText(find.byKey(const ValueKey('driver-mobile')), '12');
        await tapCreate(tester);
        expect(s.creates, isEmpty);
        await tester.enterText(find.byKey(const ValueKey('driver-mobile')), '9876543210');
        await tapCreate(tester);
        await tester.tap(find.text('Create').last);
        await settleWithDialog(tester);
        expect((s.creates.single.data as Map)['driverMobile'], '9876543210');
        expect((s.creates.single.data as Map).containsKey('outScannedShipmentIds'), isFalse);
        expect(s.outScans, isEmpty);
        expect(s.shorts, isEmpty);
      });

      testWidgets('lost answer: no retry, list reloads', (tester) async {
        final s = await open(
          tester,
          extra: const [],
          branchType: 'HUB',
          shipments: [atCustomer('s1', 'AWB1')],
          createTimesOut: true,
        );
        await tester.tap(find.text('Pickup to my hub'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('BK-s1'));
        final loads = s.loads();
        await tapCreate(tester);
        await tester.tap(find.text('Create').last);
        await settleWithDialog(tester);
        expect(s.creates, hasLength(1));
        expect(s.loads(), loads + 1);
      });

      for (final type in ['BRANCH', 'PICKUP_DELIVERY_PARTNER']) {
        testWidgets('not offered at a $type', (tester) async {
          await open(tester, extra: outScan, branchType: type);
          expect(find.text('Pickup to my hub'), findsNothing);
        });
      }
    });

    testWidgets('without MANIFEST_DISPATCH: one Create button, no trip details', (tester) async {
      await open(tester, extra: const []);
      expect(find.text('Manifest Create'), findsOneWidget);
      expect(find.text('Trip details (optional)'), findsNothing);
      expect(find.byKey(const ValueKey('create-dispatch')), findsNothing);
      expect(find.text('Select shipments first'), findsOneWidget);
    });

    testWidgets('hired vehicle: added, selected, and its charge resets on vehicle change', (tester) async {
      final r = await open(tester, extra: const [], roles: const ['BRANCH_MANAGER']);
      await tester.ensureVisible(find.text('Add hired vehicle (vehicle no.)'));
      await tester.tap(find.text('Add hired vehicle (vehicle no.)'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('new-vehicle-number')), 'MH14ZZ9999');
      await tester.ensureVisible(find.text('Save vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save vehicle'));
      await tester.pumpAndSettle();
      expect((r.hired.single.data as Map)['vehicleType'], 'OTHER');
      expect(find.text('MH14ZZ9999 — Hired'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('hire-charge')), '1500');
      await chooseVehicle(tester, 'MH12XY0001 — Hired');
      expect(tester.widget<TextField>(find.byKey(const ValueKey('hire-charge'))).controller!.text, isEmpty);
      await chooseVehicle(tester, 'MH12AB1234');
      expect(find.byKey(const ValueKey('hire-charge')), findsNothing);
    });

    testWidgets('no Hired Vehicle link without permission', (tester) async {
      await open(tester, extra: const []);
      expect(find.text('Add hired vehicle (vehicle no.)'), findsNothing);
    });

    testWidgets('stock load failure offers a retry', (tester) async {
      await open(tester, extra: const [], stockFails: true);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('create twice in a burst sends one POST', (tester) async {
      final r = await open(tester, extra: const []);
      await tester.tap(find.text('BK-s1'));
      await tester.pumpAndSettle();
      await fillPanel(tester);
      await tapCreate(tester);
      await tester.tap(find.text('Create'));
      await tester.tap(find.byKey(const ValueKey('create-manifest')), warnIfMissed: false);
      await tester.pump();
      await settleWithDialog(tester);
      expect(r.creates, hasLength(1));
    });

    testWidgets('a failed reload keeps the ticks', (tester) async {
      var fail = false;
      await open(tester, extra: const [], stockFailsWhen: () => fail);
      await tester.tap(find.text('BK-s1'));
      await tester.pumpAndSettle();
      fail = true;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Create manifest (1)'), findsOneWidget);
    });

    testWidgets('after create, a failed reload leaves nothing to tick again', (tester) async {
      var fail = false;
      final r = await open(tester, extra: const [], codes: ['AWB1'], stockFailsWhen: () => fail);
      await tester.tap(find.text('BK-s1'));
      await tester.pumpAndSettle();
      await fillPanel(tester);
      await tapCreate(tester);
      fail = true;
      await tester.tap(find.text('Create'));
      await settleWithDialog(tester);
      expect(r.creates, hasLength(1));
      expect(find.text('Select shipments first'), findsOneWidget);
      await tester.tap(find.byTooltip('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Create manifest (1)'), findsNothing, reason: 'manifested shipment cannot be ticked again');
    });

    testWidgets('hire charge keeps at most two decimals; vehicle no. saved uppercase without spaces', (tester) async {
      final r = await open(tester, extra: const [], roles: const ['BRANCH_MANAGER']);
      await tester.ensureVisible(find.text('Add hired vehicle (vehicle no.)'));
      await tester.tap(find.text('Add hired vehicle (vehicle no.)'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('new-vehicle-number')), 'mh14 zz 9999');
      await tester.ensureVisible(find.text('Save vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save vehicle'));
      await tester.pumpAndSettle();
      expect((r.hired.single.data as Map)['vehicleNumber'], 'MH14ZZ9999');
      await tester.enterText(find.byKey(const ValueKey('hire-charge')), '1500.555');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('hire-charge'))).controller!.text, '1500.55');
      await tester.enterText(find.byKey(const ValueKey('hire-charge')), '1.2.3');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('hire-charge'))).controller!.text, isNot('1.2.3'));
    });
  });
}

/// Stands in for the camera: reads its codes once, after it first appears.
class _FakeCamera extends StatefulWidget {
  const _FakeCamera({required this.codes, required this.onCode, required this.onClose});

  final List<String> codes;
  final ScanFeedback Function(String code) onCode;
  final VoidCallback onClose;

  @override
  State<_FakeCamera> createState() => _FakeCameraState();
}

class _FakeCameraState extends State<_FakeCamera> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in widget.codes) {
        widget.onCode(c);
      }
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    key: const Key('fake-camera'),
    child: Align(
      alignment: Alignment.topRight,
      child: IconButton(tooltip: 'Close camera', icon: const Icon(Icons.close), onPressed: widget.onClose),
    ),
  );
}
