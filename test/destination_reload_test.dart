import 'dart:async';

import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/features/loading_sheet/presentation/manifest_panel.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _own = Branch(id: 'own', code: 'KRD', name: 'Karad', type: 'BRANCH');
const _hub = Branch(id: 'hub', code: 'PUN', name: 'Pune Hub', type: 'HUB');
const _amz = Branch(id: 'amz', code: 'AMZ', name: 'Amazing Logistics', type: 'VENDOR');

/// Serves one directory per call, in order; a null entry fails that call.
class _Repo extends MastersRepository {
  _Repo(this.responses) : super(ApiClient(Dio()));

  final List<List<Branch>?> responses;
  int calls = 0;
  Completer<void>? gate;

  @override
  Future<List<Branch>> branches() async {
    final r = responses[calls < responses.length ? calls : responses.length - 1];
    calls++;
    if (calls > 1 && gate != null) await gate!.future;
    if (r == null) throw Exception('offline');
    return r;
  }
}

Future<void> _pump(WidgetTester tester, _Repo repo) async {
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null, // as in main.dart
      overrides: [mastersRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              final all = ref.watch(branchDirectoryProvider).value ?? const <Branch>[];
              return DestinationField(
                options: destinationOptions(all, 'own'),
                selected: null,
                onChanged: (_) {},
                reload: () => reloadDestinations(ref, 'own'),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opening the picker fetches the directory again and shows a vendor added since', (tester) async {
    final repo = _Repo([
      [_own, _hub],
      [_own, _hub, _amz],
    ]);
    await _pump(tester, repo);
    expect(repo.calls, 1);

    await tester.tap(find.byKey(const ValueKey('destination-field')));
    await tester.pumpAndSettle();

    expect(repo.calls, 2);
    expect(find.text('Amazing Logistics'), findsOneWidget);
    expect(find.text('Pune Hub'), findsOneWidget);
    expect(find.text('Karad'), findsNothing, reason: 'own branch stays out');

    await tester.enterText(find.byType(TextField), 'amz');
    await tester.pumpAndSettle();
    expect(find.text('Amazing Logistics'), findsOneWidget);
    expect(find.text('Pune Hub'), findsNothing);
  });

  testWidgets('while reloading the old list stays with a loading bar', (tester) async {
    final repo = _Repo([
      [_own, _hub],
      [_own, _hub, _amz],
    ])..gate = Completer<void>();
    await _pump(tester, repo);

    await tester.tap(find.byKey(const ValueKey('destination-field')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Pune Hub'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Amazing Logistics'), findsNothing);

    repo.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Amazing Logistics'), findsOneWidget);
  });

  testWidgets('a failed reload keeps the old list and says so', (tester) async {
    final repo = _Repo([
      [_own, _hub],
      null,
    ]);
    await _pump(tester, repo);

    await tester.tap(find.byKey(const ValueKey('destination-field')));
    await tester.pumpAndSettle();

    expect(repo.calls, 2);
    expect(find.text('Pune Hub'), findsOneWidget);
    expect(find.textContaining('Could not refresh'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('destinationOptions drops the own branch and sorts by label', () {
    expect(destinationOptions([_own, _hub, _amz], 'own').map((b) => b.id), ['amz', 'hub']);
  });
}
