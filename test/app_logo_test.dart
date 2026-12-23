import 'dart:async';

import 'package:branch_ops/app.dart';
import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/core/storage/secure_store.dart';
import 'package:branch_ops/core/widgets/app_logo.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// Decodes the logo and draws it. Throws if the picture is not in the app.
Future<void> _drawLogo(WidgetTester t) async {
  final image = t.widget<Image>(find.descendant(of: find.byType(AppLogo), matching: find.byType(Image)));
  Object? error;
  await t.runAsync(() => precacheImage(image.image, t.element(find.byType(AppLogo)), onError: (e, _) => error = e));
  expect(error, isNull);
  await t.pump();
}

void main() {
  for (final (name, saved, size) in [
    ('sign-in page', false, const Size(400, 900)),
    ('sign-in page on a small phone', false, const Size(320, 568)),
    ('splash', true, const Size(400, 900)),
  ]) {
    testWidgets('Ambox logo on the $name', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = MemoryStore();
      if (saved) store.values['refresh'] = 'saved';
      // Never answers, so the splash stays.
      final adapter = FakeAdapter((_) => Completer<FakeResponse>().future);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            secureStoreProvider.overrideWithValue(store),
            bareDioProvider.overrideWith(
              (ref) => Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = adapter,
            ),
          ],
          child: const BranchOpsApp(),
        ),
      );
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));

      expect(find.text(saved ? 'Signing you in…' : 'Sign in'), findsOneWidget);
      await _drawLogo(t);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 2));
    });
  }
}
