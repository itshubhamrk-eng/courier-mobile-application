import 'dart:async';

import 'package:branch_ops/features/shipments/application/shipment_edit.dart';
import 'package:branch_ops/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Map<String, dynamic> _item({String? invoiceId, num qty = 2, num weight = 3.5, num declared = 7000}) => {
  'id': 'it1',
  'itemName': 'Parcel',
  'quantity': qty,
  'weight': weight,
  'lengthCm': 10,
  'widthCm': null,
  'heightCm': null,
  'declaredValue': declared,
  'fragile': false,
  'dangerousGoods': false,
  'invoiceId': invoiceId,
  'hsnCode': '8471',
  'quantityUnit': 'NOS',
  'taxableValue': null,
  'cgstRate': null,
  'sgstRate': null,
  'igstRate': null,
  'cessRate': null,
};

Map<String, dynamic> _shipment({
  String status = 'BOOKED',
  List<Map<String, dynamic>>? items,
  num? invoiceValue = 7000,
}) => {
  'id': 's1',
  'shipmentNumber': 'DKT-1',
  'trackingNumber': 'AWB1',
  'status': status,
  'version': 4,
  'bookingBranchId': 'hub-1',
  'pickupPincode': '411001',
  'deliveryPincode': '442401',
  'senderName': 'Asha',
  'senderAddress': 'Plot 12',
  'senderContact': '9000000000',
  'receiverName': 'Ravi',
  'receiverAddress': 'Station Road',
  'receiverContact': '9876543210',
  'serviceTypeId': 'svc-1',
  'packageTypeId': null,
  'paymentModeId': 'pm-paid',
  'shipmentType': 'NON_DOCUMENT',
  'bookingDate': '2027-01-02',
  'declaredValue': 7000,
  'invoiceValue': invoiceValue,
  'numberOfPackages': 2,
  'remarks': '',
  'appointmentDelivery': false,
  'appointmentDate': null,
  'appointmentTimeSlot': null,
  'insuranceApplicable': false,
  'deliveryType': 'DOOR',
  'bookedAt': 'HUB',
  'items': items ?? [_item(invoiceId: 'inv-1')],
};

void main() {
  const edit = ShipmentEdit(
    senderName: 'Asha Traders',
    senderAddress: 'Plot 12',
    senderContact: '9000000000',
    receiverName: 'Ravi Kumar',
    receiverAddress: 'Station Road, Ballarpur',
    receiverContact: '9876543211',
    pieces: 3,
    weight: 4.25,
    declared: 8000,
  );

  group('update body', () {
    test('sends the version, the edited parties and parcel, and everything else as booked', () {
      final b = shipmentUpdateBody(
        raw: _shipment(),
        invoiceNoById: {'inv-1': 'INV-9'},
        charges: {'otherCharges': 50, 'appointmentDeliveryCharge': 0, 'doorDeliveryCharge': 30},
        edit: edit,
      );
      expect(b['version'], 4);
      expect(
        [b['senderName'], b['receiverName'], b['receiverAddress'], b['receiverContact']],
        ['Asha Traders', 'Ravi Kumar', 'Station Road, Ballarpur', '9876543211'],
      );
      expect(
        [b['pickupPincode'], b['deliveryPincode'], b['serviceTypeId'], b['paymentModeId']],
        ['411001', '442401', 'svc-1', 'pm-paid'],
      );
      expect(
        [b['shipmentType'], b['bookingDate'], b['deliveryType'], b['bookedAt']],
        ['NON_DOCUMENT', '2027-01-02', 'DOOR', 'HUB'],
      );
      final item = (b['items'] as List).single as Map;
      expect([item['quantity'], item['weight'], item['declaredValue']], [3, 4.25, 8000]);
      expect(
        [item['hsnCode'], item['quantityUnit'], item['invoiceNumber'], item['lengthCm']],
        ['8471', 'NOS', 'INV-9', 10],
      );
      expect(item.containsKey('id'), isFalse);
      expect([b['numberOfPackages'], b['declaredValue'], b['invoiceValue']], [3, 8000, 8000]);
      expect([b['otherCharges'], b['appointmentDeliveryCharge'], b['doorDeliveryCharge']], [50, null, 30]);
      expect([b['remarks'], b['appointmentDelivery'], b['insuranceApplicable']], [null, null, null]);
    });

    test('no invoice value booked: none is sent', () {
      final b = shipmentUpdateBody(
        raw: _shipment(invoiceValue: null),
        invoiceNoById: const {},
        charges: const {},
        edit: edit,
      );
      expect(b['invoiceValue'], isNull);
    });

    test('several items: the parcel cannot be edited here and the items go back as booked', () {
      final raw = _shipment(
        items: [_item(qty: 1, weight: 2, declared: 3000), _item(qty: 2, weight: 5, declared: 4000)],
      );
      expect(canEditParcel(raw), isFalse);
      final b = shipmentUpdateBody(raw: raw, invoiceNoById: const {}, charges: const {}, edit: edit);
      expect([for (final i in b['items'] as List) (i as Map)['weight']], [2, 5]);
      expect([b['numberOfPackages'], b['declaredValue']], [3, 7000]);
      expect(b['receiverName'], 'Ravi Kumar', reason: 'the parties still change');
    });

    test('one item can be edited', () {
      expect(canEditParcel(_shipment()), isTrue);
    });
  });

  group('Edit Shipment screen', () {
    late List<RequestOptions> puts;
    late int putStatus;

    Future<void> open(WidgetTester tester, {String branchType = 'HUB', String status = 'BOOKED'}) async {
      puts = [];
      final c = await pumpSignedInApp(tester, (r) async {
        if (r.path == '/api/v1/shipments/s1' && r.method == 'PUT') {
          puts.add(r);
          if (putStatus == 409) return (status: 409, body: errorBody('Stale version', code: 'CONFLICT'));
          if (putStatus != 200) {
            return (status: putStatus, body: errorBody('Shipment DKT-1 can only be edited while BOOKED'));
          }
          return (status: 200, body: ok({..._shipment(), 'receiverName': 'Ravi Kumar', 'version': 5}));
        }
        return switch (r.path) {
          '/api/v1/shipments/s1' => (status: 200, body: ok(_shipment(status: status))),
          '/api/v1/shipments/s1/charges' => (status: 200, body: ok({'otherCharges': 0, 'netAmount': 412})),
          '/api/v1/shipments/s1/invoices' => (
            status: 200,
            body: ok([
              {'id': 'inv-1', 'invoiceNumber': 'INV-9'},
            ]),
          ),
          '/api/v1/branches/directory' => (
            status: 200,
            body: ok({
              'content': [
                {'id': 'branch-1', 'branchName': 'Pune', 'branchCode': 'PUN', 'branchType': branchType},
              ],
            }),
          ),
          _ => (status: 200, body: ok(null)),
        };
      });
      unawaited(c.read(routerProvider).push('/shipments/s1'));
      await tester.pumpAndSettle();
    }

    setUp(() => putStatus = 200);

    testWidgets('a hub login sees Edit on a Booked shipment', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('edit-shipment')), findsOneWidget);
    });

    testWidgets('no Edit for a branch login, or once the shipment has left Booked', (tester) async {
      await open(tester, branchType: 'BRANCH');
      expect(find.byKey(const ValueKey('edit-shipment')), findsNothing);
    });

    testWidgets('no Edit on a dispatched shipment', (tester) async {
      await open(tester, status: 'DISPATCHED');
      expect(find.byKey(const ValueKey('edit-shipment')), findsNothing);
    });

    testWidgets('changing the receiver saves once with the version and goes back', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('edit-shipment')));
      await tester.pumpAndSettle();
      expect(find.text('Edit DKT-1'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('edit-receiverName')), 'Ravi Kumar');
      await tester.enterText(find.byKey(const ValueKey('edit-weight')), '4.25');
      await tester.ensureVisible(find.byKey(const ValueKey('edit-save')));
      await tester.tap(find.byKey(const ValueKey('edit-save')));
      await tester.pumpAndSettle();
      expect(puts, hasLength(1));
      final body = puts.single.data as Map;
      expect([body['version'], body['receiverName']], [4, 'Ravi Kumar']);
      expect(((body['items'] as List).single as Map)['invoiceNumber'], 'INV-9');
      expect(((body['items'] as List).single as Map)['weight'], 4.25);
      expect(find.text('Edit DKT-1'), findsNothing, reason: 'back on the shipment');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('a blank receiver name is stopped before saving', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('edit-shipment')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('edit-receiverName')), ' ');
      await tester.ensureVisible(find.byKey(const ValueKey('edit-save')));
      await tester.tap(find.byKey(const ValueKey('edit-save')));
      await tester.pumpAndSettle();
      expect(puts, isEmpty);
      expect(find.text('Required'), findsOneWidget);
    });

    testWidgets('a stale version says so and reloads; a refusal shows the server message', (tester) async {
      putStatus = 409;
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('edit-shipment')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('edit-save')));
      await tester.tap(find.byKey(const ValueKey('edit-save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('changed since you opened it'), findsOneWidget);
      expect(find.text('Edit DKT-1'), findsOneWidget, reason: 'stays on the form');

      putStatus = 422;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('edit-save')));
      await tester.tap(find.byKey(const ValueKey('edit-save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('can only be edited while BOOKED'), findsWidgets);
    });
  });
}
