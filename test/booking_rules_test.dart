import 'package:flutter_test/flutter_test.dart';

import 'support/http_fakes.dart';

import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/features/booking/application/booking_draft.dart';
import 'package:branch_ops/features/booking/data/booking_repository.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:dio/dio.dart';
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
          threshold: 50000,
        ),
        'The invoices add up to ₹150 but the Declared Value is ₹200.',
      );
      expect(
        quickGstReason(
          required: false,
          invoices: [const InvoiceLine()],
          declared: 1,
          eway: e.copyWith(consigneeGstin: 'ABC'),
          threshold: 50000,
        ),
        'ABC is not a 15-character GSTIN.',
      );
      expect(
        quickGstReason(required: false, invoices: [const InvoiceLine()], declared: 1, eway: e, threshold: 50000),
        isNull,
      );
      expect(
        quickGstReason(required: true, invoices: [const InvoiceLine()], declared: 60000, eway: e, threshold: 50000),
        'E-Way Bill needed: enter the invoice number.',
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine(no: 'A')],
          declared: 60000,
          eway: e,
          threshold: 50000,
        ),
        'E-Way Bill needed: enter the HSN code (4, 6 or 8 digits).',
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine(no: 'A')],
          declared: 60000,
          eway: e.copyWith(ewayBillNumber: '123'),
          threshold: 50000,
        ),
        'An E-Way Bill number is 12 or 14 digits.',
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine()],
          declared: 60000,
          eway: e.copyWith(ewayBillNumber: '123412341234'),
          threshold: 50000,
        ),
        isNull,
      );
      expect(
        quickGstReason(
          required: true,
          invoices: [const InvoiceLine(no: 'A')],
          declared: 60000,
          eway: e.copyWith(hsnCode: '8471'),
          threshold: 50000,
        ),
        isNull,
      );
    });

    test('an invoice number the server would refuse is named before booking', () {
      String? reason(List<InvoiceLine> lines) => quickGstReason(
        required: false,
        invoices: lines,
        declared: invoiceTotal(lines),
        eway: EwayInput(invoiceDate: DateTime(2026, 12, 20)),
        threshold: 50000,
      );
      expect(reason([InvoiceLine(no: 'A' * 50, value: '100')]), isNull);
      // All the numbers typed in the first box, their values in their own rows.
      expect(
        reason([InvoiceLine(no: 'A' * 51, value: '100'), const InvoiceLine(value: '1090')]),
        'Invoice no in row 1 is too long (51 characters, limit 50). Put one invoice number in each row.',
      );
      expect(
        reason([const InvoiceLine(no: 'A', value: '100'), const InvoiceLine(value: '1090'), const InvoiceLine()]),
        'Row 2 has a value of ₹1,090 but no invoice number.',
      );
      // No invoice numbers at all stays allowed: the values only make up the Declared Value.
      expect(reason([const InvoiceLine(value: '100'), const InvoiceLine(value: '1090')]), isNull);

      List<InvoiceLine> many(int n, String no) => [for (var i = 0; i < n; i++) InvoiceLine(no: '$no$i', value: '1')];
      const tooMany = 'Too many invoices for one booking. Remove some and book them separately.';
      expect(reason(many(20, 'INV-')), isNull);
      expect(reason(many(21, 'INV-')), tooMany);
      expect(reason(many(15, 'B' * 40)), tooMany);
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
    test('new draft: one piece, parcel', () {
      const d = BookingDraft();
      expect(d.pieces, '1');
      expect(d.parcelType, ParcelType.parcel);
    });

    test('afterBooking keeps the sender side and clears everything about the parcel', () {
      final d = const BookingDraft().copyWith(
        clientId: 'c1',
        consignorName: 'Krupa',
        senderPincode: '411001',
        shipmentNo: 'X1',
        pieces: '3',
        weight: '1.5',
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
      );
      final n = d.afterBooking();
      expect([n.clientId, n.consignorName, n.senderPincode, n.consigneeName], ['c1', 'Krupa', '411001', '']);
      expect([n.shipmentNo, n.weight, n.receiverPincode, n.phone, n.declared], ['', '', '', '', '']);
      expect(n.areaId, isNull);
      expect(n.pieces, '1');
      expect(n.invoices, [const InvoiceLine()]);
      expect(
        [n.eway.ewayBillNumber, n.eway.hsnCode, n.eway.consignorGstin, n.eway.consigneeGstin],
        ['', '', '27AAPFU0939F1ZV', ''],
      );
      expect([n.pickupId, n.pickupNo], [null, null]);
    });

    test('phone: +91, 91 and 0 prefixes are dropped', () {
      expect(BookingDraft.cleanPhone('+91 98765 43210'), '9876543210');
      expect(BookingDraft.cleanPhone('919876543210'), '9876543210');
      expect(BookingDraft.cleanPhone('09876543210'), '9876543210');
      expect(BookingDraft.cleanPhone('98765432109999'), '9876543210');
    });

    test('create request: weight in kg, document type, invoice text, E-Way only above threshold', () {
      final d = const BookingDraft().copyWith(
        clientId: 'c1',
        paymentModeId: 'pm-tbb',
        consignorName: 'Krupa',
        senderPincode: '411001',
        parcelType: ParcelType.document,
        pieces: '2',
        weight: '1.5',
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

  group('data', () {
    ApiClient api(FakeAdapter a) => ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = a);

    Map<String, dynamic> customer({List<Map<String, dynamic>> addresses = const [], String? billingPincode}) => {
      'id': 'c1',
      'displayName': 'Krupa',
      'mobile': '9000000000',
      'gstNumber': '27AAPFU0939F1ZV',
      'defaultPaymentMode': 'CREDIT',
      'addresses': addresses,
      'billingAddressLine1': 'Bhosari MIDC',
      'billingCity': 'Pune',
      'billingState': 'MH',
      'billingPincode': billingPincode,
    };

    test('client default payment mode maps to the mode code', () {
      const modes = [
        Option(id: 'p', code: 'PAID', name: 'Paid'),
        Option(id: 't', code: 'TBB', name: 'TBB'),
        Option(id: 'tp', code: 'TO_PAY', name: 'To pay'),
      ];
      expect(paymentModeIdFor('CREDIT', modes), 't');
      expect(paymentModeIdFor('TOPAY', modes), 'tp');
      expect(paymentModeIdFor('PAID', modes), 'p');
      expect(paymentModeIdFor('WHATEVER', modes), 't');
      expect(paymentModeIdFor(null, modes), isNull);
    });

    test('consignor fill: default pickup address with its pincode id, else billing with its pincode', () {
      final withAddress = CustomerDetail.fromJson(
        customer(
          addresses: [
            {
              'status': 'ACTIVE',
              'addressUsage': 'DELIVERY',
              'addressLine1': 'Drop St',
              'pincodeId': 'pin-d',
              'isDefaultDelivery': true,
            },
            {
              'status': 'ACTIVE',
              'addressUsage': 'PICKUP',
              'addressLine1': 'Plot 12',
              'landmark': 'Gate 2',
              'pincodeId': 'pin-p',
              'isDefaultPickup': true,
            },
          ],
        ),
      );
      final f = withAddress.consignorFill();
      expect(
        [f.name, f.phone, f.address, f.pincodeId, f.pincode, f.gstin],
        ['Krupa', '9000000000', 'Plot 12, Gate 2', 'pin-p', null, '27AAPFU0939F1ZV'],
      );
      final g = withAddress.consigneeFill();
      expect([g.address, g.pincodeId], ['Drop St', 'pin-d']);
      final billing = CustomerDetail.fromJson(customer(billingPincode: '411026')).consignorFill();
      expect([billing.address, billing.pincode, billing.pincodeId], ['Bhosari MIDC, Pune, MH', '411026', null]);
    });

    test('client with no pincode anywhere resolves to null without a request', () async {
      final adapter = FakeAdapter((_) async => (status: 500, body: null));
      final repo = BookingRepository(api(adapter));
      expect(await repo.resolvePincode(CustomerDetail.fromJson(customer()).consignorFill()), isNull);
      expect(adapter.requests, isEmpty);
    });

    test('a pincode id is looked up to its 6-digit code; a failed lookup is null', () async {
      final adapter = FakeAdapter(
        (r) async => r.path == '/api/v1/global-masters/pincodes/pin-p'
            ? (status: 200, body: ok({'id': 'pin-p', 'code': '411001'}))
            : (status: 500, body: errorBody('boom')),
      );
      final repo = BookingRepository(api(adapter));
      expect(
        await repo.resolvePincode(const PartyFill(name: 'K', phone: '', address: '', pincodeId: 'pin-p')),
        '411001',
      );
      expect(await repo.resolvePincode(const PartyFill(name: 'K', phone: '', address: '', pincodeId: 'pin-x')), isNull);
    });

    test('service days label', () {
      expect(const Option(id: 'a', code: 'S', name: 'S', deliveryDays: 0).daysLabel, 'Same day');
      expect(const Option(id: 'a', code: 'S', name: 'S', deliveryDays: 1).daysLabel, '1 day');
      expect(const Option(id: 'a', code: 'S', name: 'S', deliveryDays: 3).daysLabel, '3 days');
      expect(const Option(id: 'a', code: 'S', name: 'S').daysLabel, '');
      expect(Option.fromJson({'id': 'a', 'code': 'S', 'name': 'S', 'deliveryDays': 3}).deliveryDays, 3);
    });

    test('priceServices: one preview per service; a failure stays on its service', () async {
      final adapter = FakeAdapter((r) async {
        final svc = (r.data as Map)['serviceTypeId'];
        return svc == 'svc-1'
            ? (
                status: 200,
                body: ok({
                  'charges': {'netAmount': 412},
                }),
              )
            : (status: 422, body: errorBody('No rate for this lane'));
      });
      final repo = BookingRepository(api(adapter));
      const services = [
        Option(id: 'svc-1', code: 'STD', name: 'Standard'),
        Option(id: 'svc-2', code: 'EXP', name: 'Express'),
      ];
      final draft = const BookingDraft().copyWith(senderPincode: '411001', receiverPincode: '442401', weight: '1.5');
      final prices = await repo.priceServices(draft, branchId: 'br-1', services: services, ewayThreshold: 50000);
      expect(prices.map((p) => [p.service.id, p.net, p.error, p.exact]), [
        ['svc-1', 412, null, true],
        ['svc-2', null, 'No rate for this lane', true],
      ]);
      expect(adapter.requests.map((r) => (r.data as Map)['serviceTypeId']).toSet(), {'svc-1', 'svc-2'});
      expect(adapter.requests.every((r) => r.path == '/api/v1/shipments/preview'), isTrue);
      expect((adapter.requests.first.data as Map)['receiverName'], 'Preview');
    });

    test('priceServices: a validation refusal shows the field message, not the generic one', () async {
      final adapter = FakeAdapter(
        (_) async => (
          status: 400,
          body: {
            'success': false,
            'message': 'Request validation failed',
            'errorCode': 'VALIDATION_ERROR',
            'errors': [
              {'field': 'declaredValue', 'message': 'Declared Value is required'},
            ],
          },
        ),
      );
      final prices = await BookingRepository(api(adapter)).priceServices(
        const BookingDraft(),
        branchId: 'br-1',
        services: const [Option(id: 'svc-1', code: 'STD', name: 'Standard')],
        ewayThreshold: null,
      );
      expect(prices.single.error, 'Declared Value is required');
    });

    test('priceServices on a server without the preview endpoint: no net, not exact', () async {
      final adapter = FakeAdapter((_) async => (status: 404, body: errorBody('Not found')));
      final repo = BookingRepository(api(adapter));
      final prices = await repo.priceServices(
        const BookingDraft(),
        branchId: 'br-1',
        services: const [Option(id: 'svc-1', code: 'STD', name: 'Standard')],
        ewayThreshold: null,
      );
      expect([prices.single.net, prices.single.error, prices.single.exact], [null, null, false]);
    });
  });
}
