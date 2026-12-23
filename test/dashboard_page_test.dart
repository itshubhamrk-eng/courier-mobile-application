import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _all = [
  'DASHBOARD_READ',
  'SHIPMENT_CREATE',
  'SHIPMENT_READ',
  'MANIFEST_CREATE',
  'MANIFEST_READ',
  'MANIFEST_DISPATCH',
  'MANIFEST_RECEIVE',
  'HUB_IN_SCAN',
  'HUB_OUT_SCAN',
  'DELIVERY_ASSIGN',
  'DELIVERY_READ',
  'DELIVERY_UPLOAD',
];

Future<FakeResponse> _server(RequestOptions r) async {
  final q = r.queryParameters;
  return switch (r.path) {
    '/api/v1/dashboard/summary' => (
      status: 200,
      body: ok({
        'branchOverview': {
          'readyForManifest': 4,
          'manifestsAwaitingDispatch': 1,
          'podOverview': {'pendingUpload': 3},
        },
      }),
    ),
    '/api/v1/manifests/summary' => (status: 200, body: ok({'totalManifests': 2})),
    '/api/v1/manifests' => (
      status: 200,
      body: ok({
        'content': [
          {'id': 'm1', 'manifestNumber': 'MFT-1', 'shipmentCount': 1},
          {'id': 'm2', 'manifestNumber': 'MFT-2', 'shipmentCount': 1},
        ],
      }),
    ),
    '/api/v1/manifests/m1/shipments' || '/api/v1/manifests/m2/shipments' => (
      status: 200,
      body: ok([
        {'id': 's1', 'status': 'DISPATCHED'},
      ]),
    ),
    '/api/v1/shipments/summary' when q.containsKey('bookingDateFrom') => (status: 200, body: ok({'totalCount': 12})),
    '/api/v1/shipments/summary' when q.containsKey('deliveredDateFrom') => (status: 200, body: ok({'totalCount': 5})),
    '/api/v1/shipments/summary' => (
      status: 200,
      body: ok({
        'statusCounts': {'IN_SCAN': 6, 'OUT_FOR_DELIVERY': 8},
      }),
    ),
    _ => (status: 200, body: ok(null)),
  };
}

Finder _big(String label) => find.ancestor(of: find.text(label), matching: find.byKey(ValueKey('big-$label')));

void main() {
  testWidgets('four main jobs are big buttons with their pending count, the rest are under More', (t) async {
    await pumpSignedInApp(t, _server, permissions: _all);

    for (final (label, note) in [
      ('Book Shipment', 'New parcel'),
      ('Manifest & Dispatch', '4 waiting to load'),
      ('Manifest Receive', '2 manifests coming'),
      ('Upload POD', '3 pending'),
    ]) {
      expect(_big(label), findsOneWidget, reason: label);
      expect(
        find.descendant(of: _big(label), matching: find.text(note)),
        findsOneWidget,
        reason: note,
      );
    }
    for (final label in ['Track Shipment', 'Quick In-scan', 'Quick Out Scan', 'Manifest Finalize', 'Generate DRS']) {
      expect(find.text(label), findsOneWidget, reason: label);
      expect(_big(label), findsNothing);
    }
  });

  testWidgets('today strip shows booked, out for delivery and delivered', (t) async {
    await pumpSignedInApp(t, _server, permissions: _all);
    final strip = find.byKey(const Key('today-strip'));
    for (final s in ['12', 'Booked today', '8', 'Out for delivery', '5', 'Delivered today']) {
      expect(
        find.descendant(of: strip, matching: find.text(s)),
        findsOneWidget,
        reason: s,
      );
    }
  });

  testWidgets('all nine counts stay one tap away', (t) async {
    await pumpSignedInApp(t, _server, permissions: _all);
    expect(find.text('Waiting for DRS'), findsNothing);
    final row = find.text('All counts and pending work');
    await t.scrollUntilVisible(row, 120, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(row);
    await t.pumpAndSettle();
    for (final s in ['Waiting for loading', 'Open manifests', 'Pending dispatch', 'Waiting for DRS', 'POD to upload']) {
      await t.scrollUntilVisible(find.text(s), 120, scrollable: find.byType(Scrollable).first);
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });

  testWidgets('Manifest Receive opens the incoming manifests', (t) async {
    await pumpSignedInApp(t, _server, permissions: _all);
    await t.tap(find.text('Manifest Receive'));
    await t.pumpAndSettle();
    expect(find.text('Incoming manifests: tap to receive'), findsOneWidget);
  });

  testWidgets('a role sees only its own buttons; counts that failed are not guessed', (t) async {
    await pumpSignedInApp(
      t,
      (r) async => r.path == '/api/v1/dashboard/summary' || r.path == '/api/v1/manifests'
          ? (status: 500, body: errorBody('boom'))
          : _server(r),
      permissions: const ['DASHBOARD_READ', 'MANIFEST_CREATE', 'MANIFEST_READ', 'DELIVERY_UPLOAD'],
    );
    expect(find.text('Book Shipment'), findsNothing);
    expect(find.text('Generate DRS'), findsNothing);
    expect(_big('Manifest Create'), findsOneWidget);
    expect(_big('Manifest Receive'), findsOneWidget);
    expect(find.textContaining('waiting to load'), findsNothing);
    expect(find.textContaining('coming'), findsNothing);
    expect(find.textContaining(RegExp(r'^\d+ pending')), findsNothing);
  });

  for (final (name, size, scale) in [
    ('small phone, large text', const Size(320, 640), 1.3),
    ('tablet', const Size(1000, 700), 1.0),
  ]) {
    testWidgets('fits a $name', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSignedInApp(t, _server, permissions: _all);
      t.view.physicalSize = size; // pumpSignedInApp sets its own size first, and resets it afterwards
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(_big('Book Shipment'), findsOneWidget);
    });
  }
}
