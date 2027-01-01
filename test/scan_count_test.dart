import 'dart:async';

import 'package:branch_ops/core/widgets/scanner_page.dart';
import 'package:branch_ops/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/scan_tones.dart';

/// Dashboard > Scan & Count: counts shipments and packages from their labels, saves nothing.
void main() {
  Map<String, dynamic> shipment(String awb, String no, int qty) => {
    'id': 'id-$awb',
    'shipmentNumber': no,
    'trackingNumber': awb,
    'status': 'BOOKED',
    'numberOfPackages': qty,
    'receiverName': 'Sai Medicals',
    'toCity': 'Pune',
  };
  final known = {'AWB100': shipment('AWB100', '1059175', 3), 'AWB200': shipment('AWB200', '1059176', 1)};

  late List<String> calls;
  late bool offline;
  late Map<String, Completer<void>> hold;
  late ScanFeedback Function(String) camera;

  Future<void> open(WidgetTester t) async {
    calls = [];
    offline = false;
    hold = {};
    final c = await pumpSignedInApp(
      t,
      (r) async {
        if (r.path.startsWith('/api/v1/shipments')) calls.add('${r.method} ${r.path}');
        const track = '/api/v1/shipments/track/';
        if (r.path.startsWith(track)) {
          final code = Uri.decodeComponent(r.path.substring(track.length));
          await hold[code]?.future;
          if (offline) return (status: 503, body: errorBody('Server is down'));
          final s = known[code] ?? known[code.replaceFirst(RegExp(r'-\d{3}$'), '')];
          return s == null ? (status: 404, body: errorBody('Not found')) : (status: 200, body: ok(s));
        }
        if (r.path == '/api/v1/shipments') {
          final q = r.queryParameters['search'];
          return (
            status: 200,
            body: ok({
              'content': [
                for (final s in known.values)
                  if (s['shipmentNumber'] == q) s,
              ],
            }),
          );
        }
        for (final s in known.values) {
          if (r.path == '/api/v1/shipments/${s['id']}') return (status: 200, body: ok(s));
        }
        return (status: 200, body: ok(null));
      },
      permissions: ['DASHBOARD_READ', 'SHIPMENT_READ'],
      overrides: [
        inlineScannerProvider.overrideWithValue(({required onCode, required onClose}) {
          camera = onCode;
          return const Text('CAMERA');
        }),
      ],
    );
    calls.clear();
    unawaited(c.read(routerProvider).push('/scan-count'));
    await t.pumpAndSettle();
  }

  Future<void> scan(WidgetTester t, String code) async {
    camera(code);
    await t.pumpAndSettle();
  }

  void expectTotals(int shipments, int packages) {
    expect(t2(const Key('count-shipments')), '$shipments');
    expect(t2(const Key('count-packages')), '$packages');
  }

  testWidgets('dashboard has the button; it opens the counter with the camera on', (t) async {
    await pumpSignedInApp(
      t,
      (r) async => (status: 200, body: ok(<String, dynamic>{})),
      permissions: ['DASHBOARD_READ', 'SHIPMENT_READ'],
      overrides: [
        inlineScannerProvider.overrideWithValue(({required onCode, required onClose}) => const Text('CAMERA')),
      ],
    );
    await t.ensureVisible(find.text('Scan & Count'));
    await t.tap(find.text('Scan & Count'));
    await t.pumpAndSettle();
    expect(find.text('CAMERA'), findsOneWidget);
    expectTotals(0, 0);
  });

  testWidgets('counts packages and shipments; the same label never counts twice', (t) async {
    await open(t);
    await scan(t, 'AWB100-001');
    expectTotals(1, 1);
    expect(find.text('1059175'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    await scan(t, 'AWB100-003');
    expectTotals(1, 2);
    expect(t2(const Key('count-missing')), '1');
    final before = calls.length;
    await scan(t, 'AWB100-003');
    expectTotals(1, 2);
    expect(calls.length, before, reason: 'a known shipment is counted without the server');
    await scan(t, 'AWB200-001');
    expectTotals(2, 3);
    expect(calls.every((c) => c.startsWith('GET')), isTrue, reason: 'counting changes nothing on the server');
  });

  testWidgets('shows the shipment being scanned and each of its labels, scanned or not', (t) async {
    await open(t);
    await scan(t, 'AWB100-001');
    final now = find.byKey(const Key('now-scanning'));
    Finder inNow(Key group, String label) => find.descendant(
      of: find.descendant(of: now, matching: find.byKey(group)),
      matching: find.text(label),
    );
    const missing = Key('labels-missing'), scanned = Key('labels-scanned');
    expect(find.descendant(of: now, matching: find.text('1059175')), findsOneWidget);
    expect(find.descendant(of: now, matching: find.text('Sai Medicals · Pune')), findsOneWidget);
    expect(inNow(scanned, '1059175-001'), findsOneWidget);
    expect(inNow(missing, '1059175-002'), findsOneWidget);
    expect(inNow(missing, '1059175-003'), findsOneWidget);
    await scan(t, 'AWB100-003');
    expect(inNow(scanned, '1059175-003'), findsOneWidget);
    expect(inNow(missing, '1059175-003'), findsNothing);

    // The next shipment takes its place; the unfinished one still names its missing label.
    await scan(t, 'AWB200-001');
    expect(find.descendant(of: now, matching: find.text('1059176')), findsOneWidget);
    expect(find.text('Not scanned: 1059175-002'), findsOneWidget);
    expect(t2(const Key('count-missing')), '1');

    // A label of it again, even one already counted, brings it back.
    await scan(t, 'AWB100-001');
    expect(find.descendant(of: now, matching: find.text('1059175')), findsOneWidget);
  });

  testWidgets('tapping an earlier shipment opens all its labels', (t) async {
    await open(t);
    await scan(t, 'AWB100-001');
    await scan(t, 'AWB200-001');
    expect(find.text('1059175-003'), findsNothing);
    await t.tap(find.text('1059175'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('1059175-003'));
    expect(find.text('1059175-001'), findsOneWidget);
  });

  testWidgets('labels scanned while the first lookup is still running all count once', (t) async {
    await open(t);
    hold['AWB100-001'] = Completer();
    camera('AWB100-001');
    camera('AWB100-002');
    camera('AWB200-001');
    await t.pump();
    hold['AWB100-001']!.complete();
    await t.pumpAndSettle();
    expectTotals(2, 3);
  });

  testWidgets('unknown label, no network and a shipment code are said and not counted', (t) async {
    await open(t);
    await scan(t, 'XYZ-001');
    expect(find.textContaining('No shipment found'), findsOneWidget);
    expect(scanTones.played.last, isFalse);
    await scan(t, 'AWB100');
    expect(find.textContaining('has 3 boxes'), findsOneWidget);
    offline = true;
    await scan(t, 'AWB200-001');
    expect(find.textContaining('Not counted'), findsOneWidget);
    expectTotals(0, 0);
    offline = false;
    await scan(t, 'AWB200-001');
    expectTotals(1, 1);
  });

  testWidgets('a label can be typed as printed: shipment no. and box number', (t) async {
    await open(t);
    for (final v in ['1059175-002', '1059175-3', '1059176']) {
      await t.enterText(find.byType(TextField), v);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
    }
    expectTotals(2, 3);
  });

  testWidgets('remove one shipment, start again, and leaving asks first', (t) async {
    await open(t);
    await scan(t, 'AWB100-001');
    await scan(t, 'AWB200-001');
    await t.tap(find.byTooltip('Remove 1059176'));
    await t.pumpAndSettle();
    expectTotals(1, 1);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Leave the count?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expectTotals(1, 1);

    await t.tap(find.byTooltip('Start again'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Clear'));
    await t.pumpAndSettle();
    expectTotals(0, 0);
  });
}

String? t2(Key k) => (find.byKey(k).evaluate().single.widget as Text).data;
