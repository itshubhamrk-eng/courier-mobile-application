import 'package:branch_ops/core/widgets/movable_shutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemorySpots implements ShutterSpotStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  late _MemorySpots store;
  setUp(() {
    store = _MemorySpots();
    MovableShutter.store = store;
    MovableShutter.clearCache();
  });

  Future<int Function()> pumpArea(WidgetTester tester, {String spotKey = 'inline'}) async {
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: Stack(
              children: [
                MovableShutter(
                  spotKey: spotKey,
                  initial: Alignment.bottomCenter,
                  child: SizedBox(
                    key: const Key('btn'),
                    width: 80,
                    height: 40,
                    child: ElevatedButton(onPressed: () => presses++, child: const Text('Scan')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return () => presses;
  }

  testWidgets('starts at its default spot and a tap still presses it', (tester) async {
    final presses = await pumpArea(tester);
    final area = tester.getRect(find.byType(Stack).first);
    final btn = tester.getRect(find.byKey(const Key('btn')));
    expect(btn.bottom, area.bottom);
    expect(btn.center.dx, area.center.dx);
    await tester.tap(find.text('Scan'));
    expect(presses(), 1);
  });

  testWidgets('dragging moves it, it stays inside the camera, and the spot is remembered', (tester) async {
    final presses = await pumpArea(tester);
    final area = tester.getRect(find.byType(Stack).first);
    await tester.drag(find.text('Scan'), const Offset(-500, -500));
    await tester.pumpAndSettle();
    var btn = tester.getRect(find.byKey(const Key('btn')));
    expect(btn.topLeft, area.topLeft, reason: 'clamped into the top-left corner');
    expect(presses(), 0, reason: 'a drag is not a press');
    expect(store.values['scan_shutter_spot_inline'], isNotNull);

    // A new camera (same kind) opens with the button where it was left.
    await tester.pumpWidget(const SizedBox());
    await pumpArea(tester);
    btn = tester.getRect(find.byKey(const Key('btn')));
    expect(btn.topLeft, tester.getRect(find.byType(Stack).first).topLeft);
  });

  testWidgets('each camera kind keeps its own spot', (tester) async {
    await pumpArea(tester);
    await tester.drag(find.text('Scan'), const Offset(-500, -500));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await pumpArea(tester, spotKey: 'full');
    final area = tester.getRect(find.byType(Stack).first);
    expect(tester.getRect(find.byKey(const Key('btn'))).bottom, area.bottom);
  });

  testWidgets('a saved spot from storage is used when nothing is cached', (tester) async {
    store.values['scan_shutter_spot_inline'] = '1.0,-1.0';
    await pumpArea(tester);
    final area = tester.getRect(find.byType(Stack).first);
    expect(tester.getRect(find.byKey(const Key('btn'))).topRight, area.topRight);
  });

  testWidgets('a screen-wide button can leave its small host and is pressed by a tap', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              key: const Key('strip'),
              width: 300,
              height: 120,
              child: ScreenShutter(
                spotKey: 'inline_screen',
                initial: Alignment.center,
                child: SizedBox(
                  key: const Key('btn'),
                  width: 80,
                  height: 40,
                  child: ElevatedButton(onPressed: () => presses++, child: const Text('Scan')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.text('Scan'), const Offset(0, 1000));
    await tester.pumpAndSettle();
    final btn = tester.getRect(find.byKey(const Key('btn')));
    expect(btn.top, greaterThan(tester.getRect(find.byKey(const Key('strip'))).bottom), reason: 'below the strip');
    expect(btn.bottom, 800, reason: 'clamped to the screen');
    await tester.tap(find.text('Scan'));
    expect(presses, 1);
  });
}
