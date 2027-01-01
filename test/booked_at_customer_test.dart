import 'package:branch_ops/features/loading_sheet/data/loading_sheet_repository.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:branch_ops/features/shipments/data/shipment_models.dart';
import 'package:branch_ops/router.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('awaiting pickup: booked at the customer and not received yet', () {
    bool awaiting(Map<String, dynamic> j) => ShipmentSummary.fromJson({'id': 's', ...j}).awaitingPickup;
    expect(awaiting({'bookedAt': 'CUSTOMER'}), isTrue);
    expect(awaiting({'bookedAt': 'CUSTOMER', 'pickupReceivedAt': '2027-01-01T05:00:00Z'}), isFalse);
    expect(awaiting({'bookedAt': 'HUB'}), isFalse);
    expect(awaiting({}), isFalse, reason: 'a server without the feature');
  });

  test('From of a manifest: the customers of a pickup, else the branch', () {
    const branches = {'h': Branch(id: 'h', code: 'H', name: 'Pune Hub')};
    LoadingSheet sheet(Map<String, dynamic> j) => LoadingSheet.fromJson({'id': 'm', 'bookingBranchId': 'h', ...j});
    expect(sheet({'pickupToHub': true, 'pickupFromName': 'Welmade'}).fromLabel(branches), 'Welmade');
    expect(sheet({'pickupToHub': true}).fromLabel(branches), 'Pune Hub');
    expect(sheet({}).fromLabel(branches), 'Pune Hub');
  });

  testWidgets('incoming list and receive page show the customer as From', (tester) async {
    final sheet = {
      'id': 'm1',
      'manifestNumber': 'PK-1',
      'status': 'DISPATCHED',
      'bookingBranchId': 'branch-1',
      'deliveryBranchId': 'branch-1',
      'shipmentCount': 1,
      'pickupToHub': true,
      'pickupFromName': 'Welmade Industries',
    };
    final container = await pumpSignedInApp(
      tester,
      permissions: const ['DASHBOARD_READ', 'SHIPMENT_READ', 'MANIFEST_READ', 'MANIFEST_RECEIVE'],
      (r) async => switch (r.path) {
        '/api/v1/manifests' => (
          status: 200,
          body: ok({
            'content': [sheet],
          }),
        ),
        '/api/v1/manifests/m1' => (status: 200, body: ok(sheet)),
        '/api/v1/manifests/m1/shipments' => (
          status: 200,
          body: ok([
            {
              'id': 's1',
              'trackingNumber': 'AWB1',
              'shipmentNumber': 'BK-1',
              'status': 'DISPATCHED',
              'numberOfPackages': 2,
            },
          ]),
        ),
        _ => (status: 200, body: ok(null)),
      },
    );
    container.read(routerProvider).go('/delivery');
    await tester.pumpAndSettle();
    expect(find.text('From Welmade Industries'), findsOneWidget);
    await tester.tap(find.text('PK-1'));
    await tester.pumpAndSettle();
    expect(find.text('Welmade Industries'), findsOneWidget);
  });
}
