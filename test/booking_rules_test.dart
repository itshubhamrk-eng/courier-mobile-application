import 'package:flutter_test/flutter_test.dart';

import 'package:branch_ops/features/booking/application/booking_draft.dart';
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

  group('draft', () {
    test('new draft: batch locked, one piece, parcel', () {
      const d = BookingDraft();
      expect(d.locks, batchLocks);
      expect(d.pieces, '1');
      expect(d.parcelType, ParcelType.parcel);
      expect(d.allBatchLocked, isTrue);
    });

    test('lock toggles: one field, and the whole batch', () {
      final d = const BookingDraft().toggleLock(BookingLock.phone);
      expect(d.locks.contains(BookingLock.phone), isTrue);
      expect(d.toggleLock(BookingLock.phone).locks.contains(BookingLock.phone), isFalse);
      final open = d.toggleAllBatch();
      expect(open.allBatchLocked, isFalse);
      expect(open.locks, {BookingLock.phone});
      expect(open.toggleAllBatch().locks, {...batchLocks, BookingLock.phone});
    });

    test('afterBooking keeps locked, clears the rest, always clears shipment no and E-Way no', () {
      final d = const BookingDraft()
          .copyWith(
            clientId: 'c1',
            consignorName: 'Krupa',
            senderPincode: '411001',
            shipmentNo: 'X1',
            pieces: '3',
            weightGrams: '1500',
            consigneeName: 'Ram',
            receiverPincode: '442401',
            areaId: 'a1',
            phone: '9876543210',
            declared: '100',
            pickupId: 'p1',
            pickupNo: 'PK1',
            invoices: [const InvoiceLine(no: 'A', value: '100')],
            eway: EwayInput(
              invoiceDate: DateTime(2026, 12, 20),
              ewayBillNumber: '123412341234',
              hsnCode: '8471',
              consignorGstin: '27AAPFU0939F1ZV',
              consigneeGstin: 'URP',
            ),
          )
          .toggleLock(BookingLock.consignee);
      final n = d.afterBooking();
      expect([n.clientId, n.consignorName, n.senderPincode, n.consigneeName], ['c1', 'Krupa', '411001', 'Ram']);
      expect([n.shipmentNo, n.weightGrams, n.receiverPincode, n.phone, n.declared], ['', '', '', '', '']);
      expect(n.areaId, isNull);
      expect(n.pieces, '1');
      expect(n.invoices, [const InvoiceLine()]);
      expect(
        [n.eway.ewayBillNumber, n.eway.hsnCode, n.eway.consignorGstin, n.eway.consigneeGstin],
        ['', '', '27AAPFU0939F1ZV', 'URP'],
      );
      expect([n.pickupId, n.pickupNo], [null, null]);
    });

    test('afterBooking with the batch unlocked clears the client and its payment mode', () {
      final d = const BookingDraft()
          .copyWith(
            clientId: 'c1',
            clientName: 'Krupa',
            paymentModeId: 'pm',
            consignorMobile: '9000000000',
            consignorAddress: 'Pune',
            eway: EwayInput(invoiceDate: DateTime(2026, 12, 20), consignorGstin: '27AAPFU0939F1ZV'),
          )
          .toggleAllBatch();
      final n = d.afterBooking();
      expect([n.clientId, n.paymentModeId], [null, null]);
      expect([n.clientName, n.consignorMobile, n.consignorAddress, n.eway.consignorGstin], ['', '', '', '']);
      expect(n.parcelType, ParcelType.parcel);
    });

    test('phone: +91, 91 and 0 prefixes are dropped', () {
      expect(BookingDraft.cleanPhone('+91 98765 43210'), '9876543210');
      expect(BookingDraft.cleanPhone('919876543210'), '9876543210');
      expect(BookingDraft.cleanPhone('09876543210'), '9876543210');
      expect(BookingDraft.cleanPhone('98765432109999'), '9876543210');
    });

    test('create request: grams to kg, document type, invoice text, E-Way only above threshold', () {
      final d = const BookingDraft().copyWith(
        clientId: 'c1',
        paymentModeId: 'pm-tbb',
        consignorName: 'Krupa',
        senderPincode: '411001',
        parcelType: ParcelType.document,
        pieces: '2',
        weightGrams: '1500',
        consigneeName: 'Ram',
        receiverPincode: '442401',
        areaId: 'a1',
        address: 'Main Rd',
        phone: '9876543210',
        declared: '60000',
        serviceTypeId: 'svc-1',
        invoices: [const InvoiceLine(no: 'INV-1', value: '60000')],
        eway: EwayInput(invoiceDate: DateTime(2026, 12, 20), hsnCode: '8471'),
      );
      final r = d.toCreateRequest('br-1', ewayThreshold: 50000);
      expect(r['bookingBranchId'], 'br-1');
      expect(r['shipmentType'], 'DOCUMENT');
      expect(r['deliveryType'], 'DOOR');
      expect(r['items'], [
        {
          'itemName': 'Document',
          'quantity': 2,
          'weight': 1.5,
          'declaredValue': 60000,
          'hsnCode': '8471',
          'quantityUnit': 'NOS',
        },
      ]);
      expect(
        [r['declaredValue'], r['invoiceValue'], r['invoiceNumber'], r['businessCustomerId'], r['numberOfPackages']],
        [60000, 60000, 'INV-1', 'c1', 2],
      );
      expect(
        [r['senderAddress'], r['senderContact'], r['manualShipmentNumber'], r['destinationAreaId']],
        ['Krupa', '9876543210', null, 'a1'],
      );
      expect(r['ewayBill'], isNotNull);
      expect(r['gst'], isNotNull);
      expect(r.containsKey('pickupId'), isFalse);
      final low = d.copyWith(declared: '50000', pickupId: 'p1').toCreateRequest('br-1', ewayThreshold: 50000);
      expect(low['ewayBill'], isNull);
      expect(low['pickupId'], 'p1');
    });
  });
}
