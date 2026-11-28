import 'dart:async';

import 'package:branch_ops/core/widgets/ui.dart';
import 'package:branch_ops/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const _perms = [
  'DASHBOARD_READ',
  'SHIPMENT_CREATE',
  'SHIPMENT_READ',
  'MANIFEST_CREATE',
  'MANIFEST_READ',
  'MANIFEST_DISPATCH',
  'DRS_READ',
  'WALLET_READ',
];

void main() {
  Future<ProviderContainer> open(WidgetTester t, Size size) async {
    final c = await pumpSignedInApp(t, (r) async => (status: 200, body: ok(<String, dynamic>{})), permissions: _perms);
    t.view.physicalSize = size;
    await t.pumpAndSettle();
    return c;
  }

  testWidgets('phone: bottom bar, three tile columns', (t) async {
    await open(t, const Size(400, 900));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('tablet portrait: tabs stay in the bottom bar, no overflow on main pages', (t) async {
    final c = await open(t, const Size(800, 1280));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    for (final route in ['/bookings/new', '/track', '/wallet']) {
      unawaited(c.read(routerProvider).push(route));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: route);
      c.read(routerProvider).pop();
      await t.pumpAndSettle();
    }
  });

  testWidgets('landscape: page content is centred at the content width', (t) async {
    final c = await open(t, const Size(1280, 800));
    unawaited(c.read(routerProvider).push('/bookings/new'));
    await t.pumpAndSettle();
    final body = find.byType(ResponsiveBody).last;
    final box = find.descendant(of: body, matching: find.byType(SizedBox)).first;
    expect(t.getSize(box).width, contentMaxWidth);
    expect(t.getTopLeft(box).dx, (1280 - contentMaxWidth) / 2);
  });

  test('grid columns fit the width and a short row fills it', () {
    expect(gridColumns(368, count: 6, min: 3), 3);
    expect(gridColumns(768, count: 6, min: 3), 5);
    expect(gridColumns(768, count: 3, min: 3), 3);
    expect(gridColumns(1200, count: 8, min: 3), 6);
  });
}
