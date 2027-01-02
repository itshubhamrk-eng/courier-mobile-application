import 'dart:async';

import 'package:branch_ops/features/booking/application/booking_draft.dart';
import 'package:branch_ops/features/booking/application/gst_rules.dart';
import 'package:branch_ops/features/booking/presentation/quick_fields.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  final e = EwayInput(invoiceDate: DateTime(2027, 1, 2), hsnCode: '8471');

  group('per-invoice E-Way Bill No rules', () {
    String? reason(List<InvoiceLine> lines, {num? declared, EwayInput? eway, bool? required}) => quickGstReason(
      required: required ?? ewayBillRequired(declared ?? invoiceTotal(lines), 50000),
      invoices: lines,
      declared: declared ?? invoiceTotal(lines),
      eway: eway ?? e,
      threshold: 50000,
    );

    test('an invoice above the threshold needs its own number', () {
      expect(
        reason([const InvoiceLine(no: 'INV-001', value: '62000')]),
        'Invoice INV-001 is ₹62,000: enter its E-Way Bill No.',
      );
      expect(reason([const InvoiceLine(no: 'INV-001', value: '62000', eway: '331000123456')]), isNull);
    });

    test('at or below the threshold the number is optional', () {
      expect(reason([const InvoiceLine(no: 'INV-001', value: '50000')]), isNull);
      expect(
        reason([const InvoiceLine(no: 'A', value: '30000'), const InvoiceLine(no: 'B', value: '30000')]),
        isNull,
        reason: 'the shipment needs a bill (HSN given) but no single invoice is above the threshold',
      );
    });

    test('a typed number is 12 or 14 digits', () {
      expect(
        reason([const InvoiceLine(no: 'INV-001', value: '1000', eway: '12345')]),
        'Invoice INV-001: an E-Way Bill No is 12 or 14 digits.',
      );
      expect(reason([const InvoiceLine(no: 'INV-001', value: '1000', eway: '12345678901234')]), isNull);
      expect(reason([const InvoiceLine(no: 'INV-001', value: '1000', eway: '1234567890123')]), isNotNull);
    });

    test('shipment-level number: 12 or 14 digits', () {
      final lines = [const InvoiceLine(no: 'A', value: '60000', eway: '331000123456')];
      expect(reason(lines, eway: e.copyWith(ewayBillNumber: '12345678901234')), isNull);
      expect(reason(lines, eway: e.copyWith(ewayBillNumber: '123')), 'An E-Way Bill number is 12 or 14 digits.');
    });

    test('the first invoice number stands in for a blank shipment number, so no HSN is needed', () {
      expect(
        reason([
          const InvoiceLine(no: 'A', value: '60000', eway: '331000123456'),
        ], eway: EwayInput(invoiceDate: DateTime(2027, 1, 2))),
        isNull,
      );
    });
  });

  group('request shape', () {
    test('gst invoices carry ewayBillNumber only when typed', () {
      final b = gstBlock([
        const InvoiceLine(no: 'INV-001', value: '62000', eway: ' 331000123456 '),
        const InvoiceLine(no: 'INV-002', value: '1000'),
      ], e)!;
      expect(b['invoices'], [
        {
          'invoiceNumber': 'INV-001',
          'invoiceDate': '2027-01-02',
          'invoiceValue': 62000,
          'ewayBillNumber': '331000123456',
        },
        {'invoiceNumber': 'INV-002', 'invoiceDate': '2027-01-02', 'invoiceValue': 1000},
      ]);
    });

    test('ewayBill block falls back to the first invoice that has a number, and names it', () {
      final lines = [
        const InvoiceLine(no: 'INV-001', value: '10000'),
        const InvoiceLine(no: 'INV-002', value: '62000', eway: '331000123456'),
      ];
      final b = ewayBillBlock(true, lines, e)!;
      expect([b['ewayBillNumber'], b['invoiceNumber']], ['331000123456', 'INV-002']);
      final typed = ewayBillBlock(true, lines, e.copyWith(ewayBillNumber: '999900001111'))!;
      expect([typed['ewayBillNumber'], typed['invoiceNumber']], ['999900001111', 'INV-001']);
      final none = ewayBillBlock(true, [const InvoiceLine(no: 'INV-001', value: '62000')], e)!;
      expect([none['ewayBillNumber'], none['invoiceNumber']], [null, 'INV-001']);
    });

    test('InvoiceLine equality includes the E-Way Bill No', () {
      expect(const InvoiceLine(no: 'A', eway: '1'), isNot(const InvoiceLine(no: 'A')));
      expect(const InvoiceLine(no: 'A').copyWith(eway: '1'), const InvoiceLine(no: 'A', eway: '1'));
    });
  });

  testWidgets('booking: an invoice row above the threshold makes its E-Way Bill No required', (tester) async {
    Future<FakeResponse> server(RequestOptions r) async => switch (r.path) {
      '/api/v1/company-settings' => (
        status: 200,
        body: ok({
          'ewayBill': {'ewayBillMandatoryValue': 50000},
        }),
      ),
      '/api/v1/branches/directory' => (
        status: 200,
        body: ok({
          'content': [
            {'id': 'branch-1', 'name': 'Pune', 'code': 'PUN', 'postalCode': '411001', 'branchType': 'BRANCH'},
          ],
        }),
      ),
      _ => (status: 200, body: ok(null)),
    };
    final container = await pumpSignedInApp(tester, server);
    container.read(bookingDraftProvider.notifier).update((d) => d);
    unawaited(container.read(routerProvider).push('/bookings/new'));
    await tester.pumpAndSettle();

    final eway = find.byKey(const ValueKey('qb-invoiceEway-0'));
    await tester.ensureVisible(eway);
    expect(tester.widget<QuickField>(eway).required, isFalse);

    await tester.enterText(find.byKey(const ValueKey('qb-invoiceNo-0')), 'INV-001');
    await tester.enterText(find.byKey(const ValueKey('qb-invoiceValue-0')), '62000');
    await tester.pumpAndSettle();
    expect(tester.widget<QuickField>(eway).required, isTrue);
    expect(find.text('Invoice INV-001 is ₹62,000: enter its E-Way Bill No.'), findsWidgets);

    await tester.enterText(eway, '331000123456');
    await tester.pumpAndSettle();
    expect(find.text('Invoice INV-001 is ₹62,000: enter its E-Way Bill No.'), findsNothing);
    expect(container.read(bookingDraftProvider).invoices.first.eway, '331000123456');

    // Several numbers in one box: said on the screen, and nothing of the text is cut off.
    final many = List.generate(6, (i) => 'INV-2026-00$i').join(', ');
    await tester.enterText(find.byKey(const ValueKey('qb-invoiceNo-0')), many);
    await tester.pumpAndSettle();
    expect(find.textContaining('Invoice no in row 1 is too long'), findsWidgets);
    expect(container.read(bookingDraftProvider).invoices.first.no, many);
  });
}
