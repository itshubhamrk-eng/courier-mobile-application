import 'package:flutter_test/flutter_test.dart';

import 'package:branch_ops/features/booking/application/gst_rules.dart';

void main() {
  group('gst rules', () {
    test('E-Way Bill needed only strictly above the threshold', () {
      expect(ewayBillRequired(50000, 50000), isFalse);
      expect(ewayBillRequired(50001, 50000), isTrue);
      expect(ewayBillRequired(null, 50000), isFalse);
      expect(ewayBillRequired(60000, null), isFalse);
    });

    test('GSTIN: blank and URP pass; wrong check character is named', () {
      expect(gstinError(''), isNull);
      expect(gstinError('urp'), isNull);
      expect(gstinError('27AAPFU0939F1ZV'), isNull);
      expect(gstinError(' 27aapfu0939f1zv '), isNull);
      expect(gstinError('27AAPFU0939F1ZW'), '27AAPFU0939F1ZW has a wrong check character; check for a typo.');
      expect(gstinError('ABC'), 'ABC is not a 15-character GSTIN.');
    });

    test('invoice total ignores blank and invalid values', () {
      expect(invoiceTotal([const InvoiceLine(value: '100'), const InvoiceLine(value: 'x'), const InvoiceLine()]), 100);
    });

    test('invoice text keeps each value when there are several', () {
      expect(invoiceNumberText([const InvoiceLine(no: ' INV-1 ', value: '5000')]), 'INV-1');
      expect(
        invoiceNumberText([const InvoiceLine(no: 'INV-1', value: '5000'), const InvoiceLine(no: 'INV-2')]),
        'INV-1 (₹5,000), INV-2',
      );
      expect(invoiceNumberText([const InvoiceLine()]), isNull);
    });

    test('reasons, in the web order', () {
      final e = EwayInput(invoiceDate: DateTime(2026, 12, 20));
      expect(
        quickGstReason(
          required: false,
          invoices: [
            const InvoiceLine(no: 'A', value: '100'),
            const InvoiceLine(no: 'B', value: '50'),
          ],
          declared: 200,
          eway: e,
        ),
        'The invoices add up to ₹150 but the Declared Value is ₹200.',
      );
      expect(
        quickGstReason(
          required: false,
          invoices: [const InvoiceLine()],
          declared: 1,
          eway: e.copyWith(consigneeGstin: 'ABC'),
        ),
        'ABC is not a 15-character GSTIN.',
      );
      expect(quickGstReason(required: false, invoices: [const InvoiceLine()], declared: 1, eway: e), isNull);
      expect(
        quickGstReason(required: true, invoices: [const InvoiceLine()], declared: 60000, eway: e),
        'E-Way Bill needed: enter the invoice number.',
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine(no: 'A')],
          declared: 60000,
          eway: e,
        ),
        'E-Way Bill needed: enter the HSN code (4, 6 or 8 digits).',
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine(no: 'A')],
          declared: 60000,
          eway: e.copyWith(ewayBillNumber: '123'),
        ),
        'An E-Way Bill number is 12 digits.',
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine()],
          declared: 60000,
          eway: e.copyWith(ewayBillNumber: '123412341234'),
        ),
        isNull,
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine(no: 'A')],
          declared: 60000,
          eway: e.copyWith(hsnCode: '8471'),
        ),
        isNull,
      );
    });

    test('blocks: null when nothing typed; E-Way block only when required, first invoice, upper-case GSTIN', () {
      final e = EwayInput(invoiceDate: DateTime(2026, 12, 20), consignorGstin: '27aapfu0939f1zv');
      expect(gstBlock([const InvoiceLine()], EwayInput(invoiceDate: DateTime(2026, 12, 20))), isNull);
      expect(gstBlock([const InvoiceLine(no: 'A', value: '10')], e), {
        'invoices': [
          {'invoiceNumber': 'A', 'invoiceDate': '2026-12-20', 'invoiceValue': 10},
        ],
        'consignor': {'gstin': '27AAPFU0939F1ZV'},
        'consignee': null,
      });
      expect(ewayBillBlock(false, [const InvoiceLine(no: 'A')], e), isNull);
      expect(ewayBillBlock(true, [const InvoiceLine(), const InvoiceLine(no: 'B')], e), {
        'ewayBillNumber': null,
        'invoiceNumber': 'B',
        'invoiceDate': '2026-12-20',
        'documentType': 'INVOICE',
        'consignorGstin': '27AAPFU0939F1ZV',
        'consigneeGstin': null,
      });
    });
  });
}
