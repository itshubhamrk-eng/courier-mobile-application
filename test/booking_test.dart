import 'dart:async';

import 'package:branch_ops/features/auth/application/auth_controller.dart';
import 'package:branch_ops/features/booking/application/booking_draft.dart';
import 'package:branch_ops/features/booking/data/booking_repository.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Finder _field(String key) => find.byKey(ValueKey('qb-$key'));

void main() {
  group('server preview mapping', () {
    test('maps weights, charge lines, net amount and warnings as sent', () {
      final p = BookingPreview.fromJson({
        'chargeableWeight': 14.4,
        'destinationCityName': 'Satara',
        'ewayBillRequired': true,
        'walletSufficient': false,
        'walletAvailable': 100,
        'charges': {'freight': 432, 'fuelCharge': 20, 'gstAmount': 84.06, 'roundOff': -0.06, 'netAmount': 551},
      });
      expect(p.charges.netAmount, 551, reason: 'net amount from the server, never summed in the app');
      expect(p.ewayBillRequired, isTrue);
      expect(p.walletSufficient, isFalse);
    });
  });

  group('booking screen', () {
    late List<RequestOptions> creates;
    late List<RequestOptions> previews;
    late List<RequestOptions> links;
    late bool timeoutOnCreate;
    var branchType = 'BRANCH';
    var noRate = false;
    var hiddenByServer = false;

    /// Answers a preview for this weight (kg) later, to test a stale price.
    late Map<num, Completer<void>> holdPreview;
    late List<Map<String, dynamic>> areasFor442401;
    late Map<String, dynamic> client;
    late bool servicesDown;

    Future<FakeResponse> server(RequestOptions r) async {
      switch (r.path) {
        case '/api/v1/branches/directory':
          return (
            status: 200,
            body: ok({
              'content': [
                {
                  'id': 'branch-1',
                  'name': 'Pune',
                  'branchName': 'Pune',
                  'code': 'PUN',
                  'postalCode': '411001',
                  'branchType': branchType,
                },
                {'id': 'br-sat', 'branchName': 'Satara', 'branchCode': 'SAT', 'branchType': 'BRANCH'},
                {'id': 'hub-mum', 'branchName': 'Mumbai Hub', 'branchCode': 'MUMH', 'branchType': 'HUB'},
                {
                  'id': 'vnd-hyd',
                  'branchName': 'Hyderabad Express',
                  'branchCode': 'VND-HYD',
                  'branchType': 'PICKUP_DELIVERY_PARTNER',
                },
              ],
            }),
          );
        case '/api/v1/master/service-types':
          if (servicesDown) return (status: 503, body: errorBody('Service unavailable'));
          return (
            status: 200,
            body: ok({
              'content': [
                {'id': 'svc-1', 'code': 'STANDARD', 'name': 'Standard', 'deliveryDays': 3},
              ],
            }),
          );
        case '/api/v1/master/payment-modes':
          return (
            status: 200,
            body: ok({
              'content': [
                {'id': 'pm-paid', 'code': 'PAID', 'name': 'Paid'},
                {'id': 'pm-topay', 'code': 'TO_PAY', 'name': 'To pay'},
                {'id': 'pm-tbb', 'code': 'TBB', 'name': 'TBB'},
              ],
            }),
          );
        case '/api/v1/company-settings':
          return (
            status: 200,
            body: ok({
              'ewayBill': {'ewayBillMandatoryValue': 50000},
            }),
          );
        case '/api/v1/customers' when r.method == 'GET':
          final q = (r.queryParameters['search'] as String? ?? '').toLowerCase();
          return (
            status: 200,
            body: ok({
              'content': [
                if ('krupa'.contains(q) || q.isEmpty) {'id': 'c1', 'customerCode': 'C0412', 'displayName': 'Krupa'},
                if ('ramesh traders'.contains(q))
                  {'id': 'c2', 'customerCode': 'C0500', 'displayName': 'Ramesh Traders'},
              ],
            }),
          );
        case '/api/v1/customers/c1':
          return (status: 200, body: ok(client));
        case '/api/v1/customers/c2':
          return (
            status: 200,
            body: ok({
              'id': 'c2',
              'displayName': 'Ramesh Traders',
              'mobile': '9123456780',
              'addresses': [
                {
                  'status': 'ACTIVE',
                  'addressUsage': 'DELIVERY',
                  'isDefaultDelivery': true,
                  'addressLine1': 'Main Road',
                  'pincodeId': 'pin-442401',
                },
              ],
            }),
          );
        case '/api/v1/global-masters/pincodes/pin-411026':
          return (status: 200, body: ok({'id': 'pin-411026', 'code': '411026'}));
        case '/api/v1/global-masters/pincodes/pin-442401':
          return (status: 200, body: ok({'id': 'pin-442401', 'code': '442401'}));
        case '/api/v1/global-masters/pincodes':
          final code = r.queryParameters['search'];
          return (
            status: 200,
            body: ok({
              'content': [
                if (code == '442401') {'id': 'pin-442401', 'code': '442401'},
              ],
            }),
          );
        case '/api/v1/global-masters/pincodes/pin-442401/areas':
          return (status: 200, body: ok(areasFor442401));
        case '/api/v1/shipments/preview':
          previews.add(r);
          final kg = (((r.data as Map)['items'] as List).first as Map)['weight'] as num;
          await holdPreview[kg]?.future;
          return (
            status: 200,
            body: ok({
              'rateNotSet': noRate,
              'charges': hiddenByServer
                  ? {'netAmount': null, 'chargesHidden': true}
                  : {'netAmount': noRate ? 0 : (kg == 2 ? 500 : 412)},
            }),
          );
        case '/api/v1/shipments' when r.method == 'POST':
          creates.add(r);
          if (timeoutOnCreate) throw DioException(requestOptions: r, type: DioExceptionType.receiveTimeout);
          return (
            status: 201,
            body: ok({
              'id': 'shp-${creates.length}',
              'shipmentNumber': 'BK-${creates.length}',
              'status': 'BOOKED',
              'rateNotSet': noRate,
            }),
          );
        case '/api/v1/pickups/pu-1/shipment':
          links.add(r);
          return (status: 200, body: ok({'id': 'pu-1'}));
        default:
          return (status: 200, body: ok(null));
      }
    }

    Future<ProviderContainer> open(
      WidgetTester tester, {
      BookingDraft? draft,
      bool servicesFail = false,
      String type = 'BRANCH',
      List<String> roles = const ['BOOKING_OPERATOR'],
    }) async {
      branchType = type;
      hiddenByServer = false;
      noRate = false;
      creates = [];
      previews = [];
      links = [];
      timeoutOnCreate = false;
      servicesDown = servicesFail;
      holdPreview = {};
      areasFor442401 = [
        {'areaId': 'area-1', 'areaName': 'Ballarpur Road', 'cityName': 'Chandrapur', 'primary': true},
      ];
      client = {
        'id': 'c1',
        'displayName': 'Krupa',
        'mobile': '9000000000',
        'gstNumber': '27AAPFU0939F1ZV',
        'defaultPaymentMode': 'CREDIT',
        'addresses': [
          {
            'status': 'ACTIVE',
            'addressUsage': 'PICKUP',
            'isDefaultPickup': true,
            'addressLine1': 'Plot 12',
            'pincodeId': 'pin-411026',
          },
        ],
      };
      final container = await pumpSignedInApp(tester, server, roles: roles);
      if (draft != null) container.read(bookingDraftProvider.notifier).update((_) => draft);
      unawaited(container.read(routerProvider).push('/bookings/new'));
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> type(WidgetTester tester, String key, String text) async {
      await tester.ensureVisible(_field(key));
      await tester.enterText(_field(key), text);
      await tester.pump();
    }

    /// Everything but the batch, for a parcel that can be priced and booked.
    Future<void> fillParcel(WidgetTester tester, {String weight = '1.5'}) async {
      await type(tester, 'weight', weight);
      await type(tester, 'consignee', 'Ravi');
      await type(tester, 'receiverPincode', '442401');
      await type(tester, 'phone', '+91 98765 43210');
      await type(tester, 'address', 'Station Road');
      await type(tester, 'declared', '1200');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }

    Future<void> pickClient(WidgetTester tester) async {
      await type(tester, 'client', 'kru');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Krupa · C0412'));
      await tester.pumpAndSettle();
    }

    Future<void> tapBook(WidgetTester tester) async {
      await tester.tap(find.text('Book'));
      await tester.pump();
      await tester.pumpAndSettle();
    }

    testWidgets('fills a parcel, shows the Standard price and books once with the request body', (tester) async {
      await open(tester);
      expect(find.text('Booking'), findsOneWidget);
      expect(find.text('BATCH · KEPT FOR EVERY PARCEL'), findsOneWidget);
      expect(find.text('THIS PARCEL'), findsOneWidget);
      await type(tester, 'consignor', 'Asha');
      await tester.tap(find.text('Paid'));
      await fillParcel(tester);

      expect(find.text('Standard · 3 days'), findsOneWidget);
      expect(find.text('₹412.00'), findsOneWidget);
      expect(find.text('✓ Ballarpur Road, Chandrapur'), findsOneWidget);
      await tapBook(tester);

      expect(creates, hasLength(1));
      final body = creates.single.data as Map<String, dynamic>;
      expect(body['bookingBranchId'], 'branch-1');
      expect(body['serviceTypeId'], 'svc-1');
      expect(body['paymentModeId'], 'pm-paid');
      expect(body['businessCustomerId'], isNull);
      expect(body['pickupPincode'], '411001', reason: 'branch pincode by default');
      expect(body['destinationAreaId'], 'area-1');
      expect(body['receiverContact'], '9876543210');
      expect(((body['items'] as List).single as Map)['weight'], 1.5);
      expect(find.text('BK-1 booked'), findsOneWidget);
      expect(find.text('Reprint'), findsOneWidget);
      expect(find.text('1 booked'), findsOneWidget);
      // The bar goes away by itself; it must not cover later screens.
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Reprint'), findsNothing);
    });

    testWidgets('hub: Booked at Customer is sent and kept for the next parcel; Hub sends nothing', (tester) async {
      final container = await open(tester, type: 'HUB');
      await type(tester, 'consignor', 'Asha');
      await tester.tap(find.text('Paid'));
      await fillParcel(tester);
      await tapBook(tester);
      expect((creates.single.data as Map).containsKey('bookedAt'), isFalse);

      await tester.ensureVisible(find.byKey(const ValueKey('booked-at')));
      await tester.tap(find.text('Customer'));
      await tester.pumpAndSettle();
      await fillParcel(tester);
      await tapBook(tester);
      expect((creates.last.data as Map)['bookedAt'], 'CUSTOMER');
      expect(container.read(bookingDraftProvider).atCustomer, isTrue);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    testWidgets('branch: no Booked at choice, and a left-over Customer is never sent', (tester) async {
      await open(tester, draft: const BookingDraft(atCustomer: true));
      expect(find.byKey(const ValueKey('booked-at')), findsNothing);
      await type(tester, 'consignor', 'Asha');
      await tester.tap(find.text('Paid'));
      await fillParcel(tester);
      await tapBook(tester);
      expect((creates.single.data as Map).containsKey('bookedAt'), isFalse);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    group('Book on behalf of', () {
      Future<void> pickOnBehalf(WidgetTester tester, String label) async {
        await tester.ensureVisible(find.byKey(const ValueKey('on-behalf-field')));
        await tester.tap(find.byKey(const ValueKey('on-behalf-field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      testWidgets('not shown to a branch login', (tester) async {
        await open(tester);
        expect(find.byKey(const ValueKey('on-behalf-field')), findsNothing);
        expect(find.text('Book on behalf of (optional)'), findsNothing);
      });

      testWidgets('hub: the list has branches and vendors, never hubs, and can be searched', (tester) async {
        await open(tester, type: 'HUB');
        expect(find.text('Book on behalf of (optional)'), findsOneWidget);
        await tester.ensureVisible(find.byKey(const ValueKey('on-behalf-field')));
        await tester.tap(find.byKey(const ValueKey('on-behalf-field')));
        await tester.pumpAndSettle();
        expect(find.text('Satara'), findsOneWidget);
        expect(find.text('Hyderabad Express — Vendor'), findsOneWidget);
        expect(find.text('Mumbai Hub'), findsNothing);
        expect(find.textContaining('VND-HYD'), findsNothing, reason: 'a vendor code is never shown');
        await tester.enterText(find.byKey(const ValueKey('on-behalf-search')), 'hyd');
        await tester.pumpAndSettle();
        expect(find.text('Satara'), findsNothing);
        expect(find.text('Hyderabad Express — Vendor'), findsOneWidget);
      });

      testWidgets('hub: a picked branch prices and books on its behalf, and stays for the next parcel', (tester) async {
        final container = await open(tester, type: 'HUB');
        await pickOnBehalf(tester, 'Satara');
        expect(find.text('Booked for Satara: its wallet, rates and commission. Parcel stays at Pune.'), findsOneWidget);
        await type(tester, 'consignor', 'Asha');
        await tester.tap(find.text('Paid'));
        await fillParcel(tester);

        final priced = previews.last.data as Map;
        expect([priced['bookingBranchId'], priced['onBehalfOfBranchId']], ['branch-1', 'br-sat']);
        await tapBook(tester);
        final body = creates.single.data as Map;
        expect([body['bookingBranchId'], body['onBehalfOfBranchId']], ['branch-1', 'br-sat']);
        expect(container.read(bookingDraftProvider).onBehalfOfBranchId, 'br-sat', reason: 'kept for the next parcel');
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();

        // Signed out at once; the rest of logout (storage, server) is not waited for here.
        unawaited(container.read(authControllerProvider.notifier).logout());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(container.read(bookingDraftProvider).onBehalfOfBranchId, isNull, reason: 'cleared on logout');
      });

      testWidgets('hub: empty is a normal hub booking, and a pick can be cleared', (tester) async {
        await open(tester, type: 'HUB');
        await pickOnBehalf(tester, 'Satara');
        await tester.tap(find.byKey(const ValueKey('on-behalf-clear')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Booked for'), findsNothing);
        await type(tester, 'consignor', 'Asha');
        await tester.tap(find.text('Paid'));
        await fillParcel(tester);
        expect((previews.last.data as Map).containsKey('onBehalfOfBranchId'), isFalse);
        await tapBook(tester);
        final body = creates.single.data as Map;
        expect(body['bookingBranchId'], 'branch-1');
        expect(body.containsKey('onBehalfOfBranchId'), isFalse);
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
      });

      testWidgets('branch: a left-over pick is never sent', (tester) async {
        await open(
          tester,
          draft: const BookingDraft(onBehalfOfBranchId: 'br-sat', onBehalfOfName: 'Satara'),
        );
        await type(tester, 'consignor', 'Asha');
        await tester.tap(find.text('Paid'));
        await fillParcel(tester);
        expect((previews.last.data as Map).containsKey('onBehalfOfBranchId'), isFalse);
        await tapBook(tester);
        expect((creates.single.data as Map).containsKey('onBehalfOfBranchId'), isFalse);
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
      });
    });

    testWidgets('no client: PAID / TO_PAY is required; picking a client hides it and uses the client\'s mode', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'consignor', 'Asha');
      await fillParcel(tester);
      await tapBook(tester);
      expect(creates, isEmpty);
      expect(find.text('Required: Payment Mode.'), findsOneWidget);

      await pickClient(tester);
      expect(find.text('Paid'), findsNothing);
      expect(find.text('Payment: TBB (from client)'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tapBook(tester);
      expect((creates.single.data as Map)['paymentModeId'], 'pm-tbb');
      expect((creates.single.data as Map)['businessCustomerId'], 'c1');
    });

    testWidgets('TBB client: no price for staff, and the parcel still books', (tester) async {
      await open(tester);
      await pickClient(tester);
      await fillParcel(tester);
      expect(find.text('₹412.00'), findsNothing);
      expect(find.text('Credit customer (TBB)'), findsOneWidget);
      await tapBook(tester);
      expect(creates, hasLength(1));
      expect((creates.single.data as Map)['paymentModeId'], 'pm-tbb');
    });

    testWidgets('TBB client: a price the server hides is not an error and still books', (tester) async {
      await open(tester);
      hiddenByServer = true;
      await pickClient(tester);
      await fillParcel(tester);
      expect(find.text('Credit customer (TBB)'), findsOneWidget);
      expect(find.text('–'), findsNothing);
      await tapBook(tester);
      expect(creates, hasLength(1));
    });

    for (final (role, hidden) in [('BOOKING_OPERATOR', true), ('COMPANY_ADMIN', false)]) {
      testWidgets('TBB client without a rate: $role sees Rate not set, never 0, and can book', (tester) async {
        await open(tester, roles: [role]);
        noRate = true;
        hiddenByServer = hidden;
        await pickClient(tester);
        await fillParcel(tester);
        expect(find.text('Rate not set — amount is added later'), findsOneWidget);
        expect(find.text('₹0.00'), findsNothing);
        await tapBook(tester);
        expect(creates, hasLength(1));
        expect((creates.single.data as Map)['businessCustomerId'], 'c1');
        expect(find.text('BK-1 booked · Rate not set'), findsOneWidget);
      });
    }

    testWidgets('TBB client: Company Admin sees the price', (tester) async {
      await open(tester, roles: ['COMPANY_ADMIN']);
      await pickClient(tester);
      await fillParcel(tester);
      expect(find.text('₹412.00'), findsOneWidget);
      expect(find.text('Credit customer (TBB)'), findsNothing);
    });

    testWidgets('picking a client fills consignor, address, sender pincode and consignor GSTIN', (tester) async {
      final container = await open(tester);
      await pickClient(tester);
      final d = container.read(bookingDraftProvider);
      expect(
        [d.consignorName, d.consignorAddress, d.consignorMobile, d.senderPincode, d.eway.consignorGstin],
        ['Krupa', 'Plot 12', '9000000000', '411026', '27AAPFU0939F1ZV'],
      );
    });

    testWidgets('client without any pincode: the hub pincode is taken out and must be typed', (tester) async {
      final container = await open(tester);
      expect(container.read(bookingDraftProvider).senderPincode, '411001');
      client = {...client, 'addresses': <Map<String, dynamic>>[]};
      await pickClient(tester);
      expect(find.text('No pincode on file for Krupa — type the Sender Pincode.'), findsOneWidget);
      expect(container.read(bookingDraftProvider).senderPincode, '');
      await fillParcel(tester);
      await tapBook(tester);
      expect(find.text('Required: Sender Pincode.'), findsOneWidget);
      expect(creates, isEmpty);
    });

    testWidgets('client whose pickup address has no pincode: its billing pincode is used', (tester) async {
      final container = await open(tester);
      client = {
        ...client,
        'billingPincode': '422001',
        'addresses': [
          {'status': 'ACTIVE', 'addressUsage': 'PICKUP', 'isDefaultPickup': true, 'addressLine1': 'Plot 12'},
        ],
      };
      await pickClient(tester);
      final d = container.read(bookingDraftProvider);
      expect([d.consignorAddress, d.senderPincode], ['Plot 12', '422001']);
      expect(find.textContaining('No pincode on file'), findsNothing);
    });

    testWidgets('a sender pincode typed by hand survives picking a client without one', (tester) async {
      final container = await open(tester);
      client = {...client, 'addresses': <Map<String, dynamic>>[]};
      await type(tester, 'senderPincode', '413512');
      await pickClient(tester);
      expect(container.read(bookingDraftProvider).senderPincode, '413512');
    });

    testWidgets('changing the client drops the old one\'s pincode; no client brings the hub\'s back', (tester) async {
      final container = await open(tester);
      await pickClient(tester);
      expect(container.read(bookingDraftProvider).senderPincode, '411026');
      await type(tester, 'client', '');
      await tester.pumpAndSettle();
      expect(container.read(bookingDraftProvider).senderPincode, '411001');
      await pickClient(tester);
      client = {...client, 'addresses': <Map<String, dynamic>>[]};
      await type(tester, 'client', 'k');
      await pickClient(tester);
      expect(container.read(bookingDraftProvider).senderPincode, '');
    });

    testWidgets('after booking: the sender side stays, this parcel clears; no lock buttons', (tester) async {
      final container = await open(tester);
      await pickClient(tester);
      await type(tester, 'shipmentNo', 'DKT-9');
      await fillParcel(tester);
      expect(find.byIcon(Icons.lock), findsNothing);
      expect(find.byIcon(Icons.lock_open), findsNothing);
      expect(find.text('Unlock all'), findsNothing);
      await tapBook(tester);

      expect((creates.single.data as Map)['manualShipmentNumber'], 'DKT-9');
      final d = container.read(bookingDraftProvider);
      expect([d.clientId, d.consignorName, d.senderPincode, d.phone], ['c1', 'Krupa', '411026', '']);
      expect([d.shipmentNo, d.weight, d.consigneeName, d.receiverPincode, d.declared], ['', '', '', '', '']);
      final phone = tester.widget<TextField>(find.descendant(of: _field('phone'), matching: find.byType(TextField)));
      expect(phone.controller!.text, isEmpty);
      final sender = tester.widget<TextField>(
        find.descendant(of: _field('senderPincode'), matching: find.byType(TextField)),
      );
      expect(sender.controller!.text, '411026', reason: 'the screen shows the kept value');
      final weight = tester.widget<TextField>(find.descendant(of: _field('weight'), matching: find.byType(TextField)));
      expect(weight.controller!.text, isEmpty);
    });

    testWidgets('missing fields: one message listing them, nothing posted', (tester) async {
      await open(tester);
      await pickClient(tester);
      await type(tester, 'weight', '1.5');
      await tapBook(tester);
      expect(creates, isEmpty);
      expect(find.text('Required: Consignee Name, Receiver Pincode, Address, Phone, Declared Value.'), findsOneWidget);
    });

    testWidgets('E-Way Bill box appears only above the threshold and blocks booking without HSN', (tester) async {
      await open(tester);
      await pickClient(tester);
      await fillParcel(tester);
      expect(_field('hsn'), findsNothing);
      await type(tester, 'declared', '60000');
      await tester.pumpAndSettle();
      expect(_field('hsn'), findsOneWidget);
      // The price comes before the E-Way details are complete; what is missing is named.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect((previews.last.data as Map)['ewayBill'], isNull);
      expect((previews.last.data as Map)['declaredValue'], 60000);
      expect(find.text('E-Way Bill needed: enter the invoice number.'), findsOneWidget);
      await type(tester, 'invoiceNo-0', 'INV-1');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tapBook(tester);
      expect(creates, isEmpty);
      expect(find.text('E-Way Bill needed: enter the HSN code (4, 6 or 8 digits).'), findsOneWidget);

      await type(tester, 'hsn', '8471');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tapBook(tester);
      expect(creates, hasLength(1));
      expect((creates.single.data as Map)['ewayBill'], isNotNull);
    });

    testWidgets('receiver pincode not in the master: message shows and the price still comes', (tester) async {
      await open(tester, roles: ['COMPANY_ADMIN']);
      areasFor442401 = [];
      await pickClient(tester);
      await fillParcel(tester);
      expect(find.text('No areas found for this pincode.'), findsOneWidget);
      expect(find.text('₹412.00'), findsOneWidget);
    });

    testWidgets('editing weight then tapping Book at once books at the new price, never the old', (tester) async {
      await open(tester, roles: ['COMPANY_ADMIN']);
      await pickClient(tester);
      await fillParcel(tester);
      expect(find.text('₹412.00'), findsOneWidget);
      holdPreview[2] = Completer<void>();
      await type(tester, 'weight', '2');
      await tester.tap(find.text('Book'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(creates, isEmpty, reason: 'waits for the price of 2 kg');
      holdPreview[2]!.complete();
      await tester.pumpAndSettle();
      expect(creates, hasLength(1));
      expect(((creates.single.data as Map)['items'] as List).single['weight'], 2);
      expect(
        previews.where((r) => (((r.data as Map)['items'] as List).single as Map)['weight'] == 2),
        isNotEmpty,
        reason: 'priced at 2 kg before booking',
      );
    });

    testWidgets('double tap on Book posts once', (tester) async {
      await open(tester);
      await pickClient(tester);
      await fillParcel(tester);
      await tester.tap(find.text('Book'));
      await tester.tap(find.text('Book'));
      await tester.pumpAndSettle();
      expect(creates, hasLength(1));
    });

    testWidgets('timeout on booking warns about duplicates, keeps the form, does not retry', (tester) async {
      final container = await open(tester);
      await pickClient(tester);
      await fillParcel(tester);
      timeoutOnCreate = true;
      await tapBook(tester);
      expect(find.text('Booking not confirmed'), findsOneWidget);
      expect(creates, hasLength(1));
      expect(container.read(bookingDraftProvider).consigneeName, 'Ravi');
    });

    testWidgets('booking a vendor pickup shows its prefill and links the shipment back', (tester) async {
      final container = await open(
        tester,
        draft: BookingDraft(
          pickupId: 'pu-1',
          pickupNo: 'PU-1',
          consignorName: 'Asha Traders',
          consignorMobile: '9876500000',
          senderPincode: '411002',
          pieces: '3',
          weight: '1.5',
          paymentModeId: 'pm-paid',
        ),
      );
      expect(find.textContaining('Booking pickup PU-1'), findsOneWidget);
      await type(tester, 'consignee', 'Ravi');
      await type(tester, 'receiverPincode', '442401');
      await type(tester, 'phone', '9876543210');
      await type(tester, 'address', 'Station Road');
      await type(tester, 'declared', '1200');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tapBook(tester);
      final body = creates.single.data as Map;
      expect(
        [body['pickupId'], body['senderName'], body['pickupPincode'], body['numberOfPackages']],
        ['pu-1', 'Asha Traders', '411002', 3],
      );
      expect(links.single.data, {'shipmentId': 'shp-1', 'shipmentNo': 'BK-1'});
      expect(container.read(bookingDraftProvider).pickupId, isNull);
    });

    testWidgets('weight is typed in kg, to the gram, and sent as typed', (tester) async {
      await open(tester);
      expect(find.textContaining('Weight kg', findRichText: true), findsWidgets);
      final box = find.descendant(of: _field('weight'), matching: find.byType(TextField));
      String shown() => tester.widget<TextField>(box).controller!.text;
      await type(tester, 'weight', '12.5');
      expect(shown(), '12.5');
      for (final bad in ['12.5.1', '1.2345', '123456', '12,5', '-1']) {
        await type(tester, 'weight', bad);
        expect(shown(), '12.5', reason: bad);
      }
    });

    test('weight text to kg', () {
      num kg(String t) => const BookingDraft().copyWith(weight: t).weightKg;
      expect([kg('12.5'), kg('12.'), kg('.25'), kg('0.250'), kg('3'), kg(''), kg('.')], [12.5, 12, .25, .25, 3, 0, 0]);
    });

    testWidgets('no price until Declared Value is above zero; zero counts as missing', (tester) async {
      await open(tester);
      await pickClient(tester);
      await type(tester, 'weight', '1.5');
      await type(tester, 'consignee', 'Ravi');
      await type(tester, 'receiverPincode', '442401');
      await type(tester, 'phone', '9876543210');
      await type(tester, 'address', 'Station Road');
      await type(tester, 'declared', '0');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(previews, isEmpty, reason: 'the server refuses a preview without a declared value');
      expect(find.text('Enter the receiver pincode, weight and declared value to see the price'), findsOneWidget);
      await tapBook(tester);
      expect(find.text('Required: Declared Value.'), findsOneWidget);
      expect(creates, isEmpty);
    });

    testWidgets('keyboard Next leaves the Address boxes instead of adding a line', (tester) async {
      await open(tester);
      for (final key in ['address', 'consignorAddress']) {
        final box = tester.widget<TextField>(find.descendant(of: _field(key), matching: find.byType(TextField)));
        expect(box.textInputAction, TextInputAction.next, reason: key);
        expect(box.keyboardType, isNot(TextInputType.multiline), reason: '$key: Enter would add a line');
      }
    });

    testWidgets('pricing that fails outright says so instead of calculating forever', (tester) async {
      await open(tester, servicesFail: true);
      await pickClient(tester);
      await fillParcel(tester);
      expect(find.text('Calculating price…'), findsNothing);
      expect(find.textContaining('Could not price this service.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keyboard Next skips the scan icon', (tester) async {
      await open(tester);
      await type(tester, 'weight', '1.5');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      final consignee = tester.widget<TextField>(
        find.descendant(of: _field('consignee'), matching: find.byType(TextField)),
      );
      expect(consignee.focusNode!.hasFocus, isTrue);
      await type(tester, 'shipmentNo', 'X');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      final pieces = tester.widget<TextField>(find.descendant(of: _field('pieces'), matching: find.byType(TextField)));
      expect(pieces.focusNode!.hasFocus, isTrue);
    });

    testWidgets('consignee suggestion fills name, address, phone and receiver pincode', (tester) async {
      final container = await open(tester);
      await type(tester, 'consignee', 'ramesh');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ramesh Traders · C0500'));
      await tester.pumpAndSettle();
      final d = container.read(bookingDraftProvider);
      expect(
        [d.consigneeName, d.address, d.phone, d.receiverPincode, d.areaId],
        ['Ramesh Traders', 'Main Road', '9123456780', '442401', 'area-1'],
      );
    });
  });
}
