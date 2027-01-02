import 'dart:async';

import 'package:branch_ops/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Map<String, dynamic> _ship(String id, String no, int packages, {String status = 'BOOKED'}) => {
  'id': id,
  'shipmentNumber': no,
  'trackingNumber': 'AWB$id',
  'status': status,
  'numberOfPackages': packages,
  'toCity': 'Latur',
  'bookingBranchId': 'branch-1',
};

void main() {
  late List<Map<String, dynamic>> lookups;

  Future<void> open(WidgetTester tester, {List<String> permissions = const ['DASHBOARD_READ', 'SHIPMENT_READ']}) async {
    lookups = [];
    final c = await pumpSignedInApp(tester, permissions: permissions, (r) async {
      final q = r.queryParameters;
      return switch (r.path) {
        '/api/v1/shipments/track/DKT-1' ||
        '/api/v1/shipments/track/AWBs1' => (status: 200, body: ok(_ship('s1', 'DKT-1', 3))),
        '/api/v1/shipments/track/AWBs1-002' => (status: 404, body: errorBody('Not found', code: 'NOT_FOUND')),
        final p when p.startsWith('/api/v1/shipments/track/') => (
          status: 404,
          body: errorBody('Shipment not found', code: 'NOT_FOUND'),
        ),
        '/api/v1/shipments' when q.containsKey('bookingDateFrom') => () {
          lookups.add(Map.of(q));
          return (
            status: 200,
            body: ok({
              'content': [
                _ship('s1', 'DKT-1', 3),
                _ship('s2', 'DKT-2', 2),
                _ship('s3', 'DKT-3', 1, status: 'CANCELLED'),
              ],
            }),
          );
        }(),
        '/api/v1/shipments' => (status: 200, body: ok({'content': <Object>[]})),
        _ => (status: 200, body: ok(null)),
      };
    });
    unawaited(c.read(routerProvider).push('/labels/bulk'));
    await tester.pumpAndSettle();
  }

  Future<void> add(WidgetTester tester, String no) async {
    await tester.enterText(find.byKey(const ValueKey('bulk-no')), no);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  String summary(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('bulk-summary'))).data!;
  String message(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('bulk-message'))).data!;

  testWidgets('typing a shipment number adds it; the print button counts its labels', (tester) async {
    await open(tester);
    expect(find.text('Bulk Label Print'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('bulk-print'))).onPressed, isNull);

    await add(tester, 'DKT-1');
    expect(find.byKey(const ValueKey('bulk-chosen-s1')), findsOneWidget);
    expect(summary(tester), '1 shipment · 3 labels');
    expect(find.text('Print labels (3)'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('bulk-print'))).onPressed, isNotNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('bulk-no'))).controller!.text, isEmpty);
  });

  testWidgets('the same shipment twice, also by its package sticker, says it is already in the list', (tester) async {
    await open(tester);
    await add(tester, 'DKT-1');
    await add(tester, 'dkt-1');
    expect(message(tester), 'DKT-1 is already in the list.');
    await add(tester, 'AWBs1-002');
    expect(message(tester), 'DKT-1 is already in the list.');
    expect(summary(tester), '1 shipment · 3 labels');
  });

  testWidgets('a number the server does not know says so', (tester) async {
    await open(tester);
    await add(tester, 'NOPE-9');
    expect(message(tester), 'No shipment found for "NOPE-9". Check the number and try again.');
    expect(summary(tester), 'No shipments yet');
  });

  testWidgets("select from today's bookings: select all, untick one, remove with x", (tester) async {
    await open(tester);
    expect(lookups, isNotEmpty);
    final today = DateTime.now();
    final day = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    expect(
      [lookups.last['bookingBranchId'], lookups.last['bookingDateFrom'], lookups.last['bookingDateTo']],
      ['branch-1', day, day],
    );
    expect(find.byKey(const ValueKey('bulk-pick-s3')), findsNothing, reason: 'cancelled is left out');

    await tester.ensureVisible(find.byKey(const ValueKey('bulk-select-all')));
    await tester.tap(find.byKey(const ValueKey('bulk-select-all')));
    await tester.pumpAndSettle();
    expect(summary(tester), '2 shipments · 5 labels');

    await tester.ensureVisible(find.byKey(const ValueKey('bulk-pick-s2')));
    await tester.tap(find.byKey(const ValueKey('bulk-pick-s2')));
    await tester.pumpAndSettle();
    expect(summary(tester), '1 shipment · 3 labels');

    await tester.ensureVisible(find.byKey(const ValueKey('bulk-remove-s1')));
    await tester.tap(find.byKey(const ValueKey('bulk-remove-s1')));
    await tester.pumpAndSettle();
    expect(summary(tester), 'No shipments yet');
  });

  testWidgets('side menu shows Bulk Label Print to users who can see shipments', (tester) async {
    await pumpSignedInApp(
      tester,
      (r) async => (status: 200, body: ok(null)),
      permissions: const ['DASHBOARD_READ', 'SHIPMENT_READ'],
    );
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Bulk Label Print'), findsOneWidget);
  });
}
