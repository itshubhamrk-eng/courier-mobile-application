import 'dart:convert';
import 'dart:typed_data';

import 'package:branch_ops/core/storage/secure_store.dart';
import 'package:branch_ops/features/printer/thermal_print_sheet.dart';
import 'package:branch_ops/features/printer/thermal_printer.dart';
import 'package:branch_ops/features/printer/tspl.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class FakeBt implements BtPort {
  FakeBt({this.on = true, this.devices = const [], this.connects = true});
  bool on;
  List<BtDevice> devices;
  bool connects;
  String? connected;
  final written = <int>[];

  @override
  Future<bool> permission() async => true;
  @override
  Future<bool> enabled() async => on;
  @override
  Future<List<BtDevice>> paired() async => devices;
  @override
  Future<bool> connect(String mac) async {
    connected = mac;
    return connects;
  }

  @override
  Future<bool> write(List<int> bytes) async {
    written.addAll(bytes);
    return true;
  }
}

const printer = (name: '4B-2043PB-E305', mac: 'DC:0D:30:1F:E3:05');
const phone = (name: 'Ravi Buds', mac: '11:22:33:44:55:66');

Future<void> pump(WidgetTester t, FakeBt bt, MemoryStore store) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        btPortProvider.overrideWithValue(bt),
        secureStoreProvider.overrideWithValue(store),
        pdfToMonoProvider.overrideWithValue(
          (pdf, dpi) async => [
            for (var i = 0; i < 3; i++) MonoBitmap(1, 1, Uint8List.fromList([0xFF])),
          ],
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showThermalPrintSheet(c, Uint8List.fromList([1])),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('picks the label printer first, prints every label, remembers it', (t) async {
    final bt = FakeBt(devices: [phone, printer]);
    final store = MemoryStore();
    await pump(t, bt, store);

    expect(find.text('4B-2043PB-E305'), findsOneWidget);
    await t.tap(find.text('Print labels'));
    await t.pumpAndSettle();

    expect(bt.connected, printer.mac);
    final job = latin1.decode(bt.written);
    expect(job, startsWith('SIZE 72 mm,60 mm\r\nGAP 3 mm,0 mm\r\nDIRECTION 0'));
    expect('PRINT 1,1'.allMatches(job).length, 3);
    expect(find.text('3 labels sent to 4B-2043PB-E305'), findsOneWidget);
    expect(store.values['v:thermal_printer'], contains(printer.mac));
  });

  testWidgets('remembered printer and upside-down are used next time', (t) async {
    final bt = FakeBt(devices: [printer, phone]);
    final store = MemoryStore()..values['v:thermal_printer'] = '${phone.mac}\n1\n${phone.name}';
    await pump(t, bt, store);
    await t.tap(find.text('Print labels'));
    await t.pumpAndSettle();
    expect(bt.connected, phone.mac);
    expect(latin1.decode(bt.written), contains('DIRECTION 1'));
  });

  testWidgets('Bluetooth off: says so, prints nothing', (t) async {
    final bt = FakeBt(on: false, devices: [printer]);
    await pump(t, bt, MemoryStore());
    expect(find.text('Turn on Bluetooth to print labels.'), findsOneWidget);
    expect(bt.written, isEmpty);
  });

  testWidgets('no paired devices: tells how to pair', (t) async {
    await pump(t, FakeBt(), MemoryStore());
    expect(find.textContaining('PIN 0000'), findsOneWidget);
    expect(find.text('Print labels'), findsNothing);
  });

  testWidgets('printer does not connect: error shown, sheet stays open', (t) async {
    final bt = FakeBt(devices: [printer], connects: false);
    await pump(t, bt, MemoryStore());
    await t.tap(find.text('Print labels'));
    await t.pumpAndSettle();
    expect(find.textContaining('Could not connect to 4B-2043PB-E305'), findsOneWidget);
    expect(find.text('Print labels'), findsOneWidget);
    expect(bt.written, isEmpty);
  });
}
