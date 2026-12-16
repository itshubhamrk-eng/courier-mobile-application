import 'package:branch_ops/features/loading_sheet/presentation/manifest_panel.dart';
import 'package:flutter/material.dart';
import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/features/loading_sheet/data/loading_sheet_repository.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:branch_ops/features/thc/data/thc_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

ShipmentSummary _s({String? next, String? delivery}) => ShipmentSummary(
  id: 'x',
  shipmentNumber: 'S',
  trackingNumber: 'A',
  status: 'BOOKED',
  currentLocationId: 'branch-1',
  nextLocationId: next,
  deliveryBranchId: delivery,
);

Map<String, dynamic> _shipmentJson(String id, String awb) => {
  'id': id,
  'shipmentNumber': 'BK-$id',
  'trackingNumber': awb,
  'status': 'BOOKED',
  'currentLocationId': 'branch-1',
};

void main() {
  group('lane and input rules', () {
    test('wrongLane flags only shipments routed somewhere else', () {
      final free = _s();
      final toDest = _s(next: 'hub-1');
      final elsewhere = _s(delivery: 'branch-9');
      expect(fixedStop(free), isNull);
      expect(fixedStop(_s(next: 'a', delivery: 'b')), 'a');
      expect(wrongLane([free, toDest, elsewhere], 'hub-1'), [elsewhere]);
      expect(wrongLane([elsewhere], null), isEmpty);
    });

    test('driver mobile and name rules match the web page', () {
      expect(validDriverMobile('9876543210'), isTrue);
      expect(validDriverMobile('+91 98765-43210'), isTrue);
      expect(validDriverMobile('12ab'), isFalse);
      expect(validDriverMobile('123456'), isFalse);
      expect(driverNameError('  '), isNotNull);
      expect(driverNameError('x' * 121), isNotNull);
      expect(driverNameError('Ramesh'), isNull);
    });

    test('destination kinds', () {
      expect(destinationKind('HUB'), 'Hub');
      expect(destinationKind('CP'), 'CP');
      expect(destinationKind('PICKUP_DELIVERY_PARTNER'), 'Vendor');
      expect(destinationKind('BRANCH'), 'Branch');
      expect(destinationKind(null), 'Branch');
    });

    test('hired vehicles are flagged and labelled', () {
      final v = Vehicle.fromJson({'id': 'v1', 'vehicleNumber': 'MH12AB1234', 'hired': true});
      expect(v.hired, isTrue);
      expect(v.label, contains('Hired'));
      expect(Vehicle.fromJson({'id': 'v2', 'vehicleNumber': 'X'}).hired, isFalse);
      expect(ShipmentSummary.fromJson({..._shipmentJson('s1', 'A1'), 'actualWeight': 4.5}).actualWeight, 4.5);
    });
  });

  group('requests', () {
    late FakeAdapter adapter;
    late LoadingSheetRepository repo;
    late ThcRepository thc;
    const hub = Branch(id: 'hub-1', code: 'HB', name: 'Pune Hub', type: 'HUB');
    const branch = Branch(id: 'b-2', code: 'BR', name: 'Satara', type: 'BRANCH');
    setUp(() {
      adapter = FakeAdapter(
        (r) async => (
          status: 200,
          body: ok(
            r.method == 'POST'
                ? {'id': 'm1', 'manifestNumber': 'LS-1', 'status': 'CREATED', 'vehicleNumber': 'MH12', 'hired': true}
                : {'content': <Object>[]},
          ),
        ),
      );
      final api = ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = adapter);
      repo = LoadingSheetRepository(api);
      thc = ThcRepository(api);
    });

    test('stock asks for everything waiting here, like the web page', () async {
      await repo.stock(branchId: 'branch-1');
      final r = adapter.requests.single;
      expect(r.path, '/api/v1/shipments');
      expect(r.queryParameters['currentLocationId'], 'branch-1');
      expect(r.queryParameters['status'], ['BOOKED', 'READY_FOR_MANIFEST']);
      expect(r.queryParameters['flowType'], 'STANDARD');
      expect(r.queryParameters['size'], 100, reason: 'server cap; later pages are fetched too');
      expect(r.queryParameters.containsKey('unassignedDeliveryBranch'), isFalse);
    });

    Future<Map<String, dynamic>> create(Branch to, {num? hireCharge, List<String> out = const []}) async {
      await repo.create(
        branchId: 'branch-1',
        destination: to,
        shipmentIds: ['s1', 's2'],
        driverName: '  Ramesh ',
        driverMobile: ' 9876543210 ',
        vehicleId: 'v1',
        hireCharge: hireCharge,
        outScannedShipmentIds: out,
      );
      return adapter.requests.last.data as Map<String, dynamic>;
    }

    test('create sends driver and vehicle; hubTransfer only for a hub', () async {
      final toHub = await create(hub, out: ['s1']);
      expect(toHub['hubTransfer'], true);
      expect(toHub['deliveryBranchId'], 'hub-1');
      expect(toHub['bookingBranchId'], 'branch-1');
      expect(toHub['deliveryMode'], 'BRANCH_DELIVERY');
      expect(toHub['driverName'], 'Ramesh');
      expect(toHub['driverMobile'], '9876543210');
      expect(toHub['vehicleId'], 'v1');
      expect(toHub['outScannedShipmentIds'], ['s1']);
      expect(toHub.containsKey('hireCharge'), isFalse);
      final toBranch = await create(branch, hireCharge: 1500);
      expect(toBranch['hubTransfer'], false);
      expect(toBranch['hireCharge'], 1500);
      expect(toBranch.containsKey('outScannedShipmentIds'), isFalse);
      expect(LoadingSheet.fromJson({'id': 'm', 'outScannedCount': 2}).outScannedCount, 2);
    });

    test('hired vehicle is posted as OTHER', () async {
      final v = await thc.addHiredVehicle(number: 'MH12', description: 'Tempo');
      final r = adapter.requests.single;
      expect(r.path, '/api/v1/vehicles/hired');
      expect(r.data, {'vehicleNumber': 'MH12', 'vehicleType': 'OTHER', 'remarks': 'Tempo'});
      expect(v.hired, isTrue);
    });
  });

  testWidgets('empty Delivery Vendor shows only its label, no text under it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DestinationField(options: const [], selected: null, onChanged: (_) {}),
        ),
      ),
    );
    expect(find.textContaining('Search hub'), findsNothing);
    expect(find.text('Delivery Vendor *'), findsOneWidget);
  });
}
