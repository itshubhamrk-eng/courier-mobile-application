import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_response.dart';
import '../../masters/data/masters.dart';
import '../../shipments/data/shipment_models.dart';

/// A loading sheet is a courier-service manifest (`/api/v1/manifests`).
class LoadingSheet {
  const LoadingSheet({
    required this.id,
    required this.number,
    required this.status,
    required this.bookingBranchId,
    this.deliveryBranchId,
    this.deliveryMode,
    this.shipmentCount = 0,
    this.totalPackages = 0,
    this.totalWeight,
    this.createdAt,
    this.dispatchedAt,
    this.vehicleId,
    this.driverUserId,
    this.driverName,
    this.driverMobile,
    this.remarks,
    this.outScannedCount,
    this.pickupToHub = false,
    this.pickupFromName,
  });

  final String id;
  final String number;

  /// CREATED (open, waiting for THC) → DISPATCHED → COMPLETED.
  final String status;
  final String bookingBranchId;
  final String? deliveryBranchId;
  final String? deliveryMode;
  final int shipmentCount;
  final int totalPackages;
  final num? totalWeight;
  final DateTime? createdAt;
  final DateTime? dispatchedAt;
  final String? vehicleId;
  final String? driverUserId;

  /// Driver typed on Manifest Create (or Dispatch); no staff account needed.
  final String? driverName;
  final String? driverMobile;
  final String? remarks;

  /// How many shipments the server out-scanned on create; null when it did not say.
  final int? outScannedCount;

  /// A "Pickup to my hub" manifest: parcels booked at the customer, brought to the hub that booked them.
  final bool pickupToHub;

  /// The customers a pickup manifest collects from, joined by the server.
  final String? pickupFromName;

  /// Shown as From: the customers of a pickup manifest, else the branch it left from.
  String? fromLabel(Map<String, Branch> branches) => manifestFrom(pickupFromName, bookingBranchId, branches);

  bool get isOpen => status == 'CREATED';

  factory LoadingSheet.fromJson(Map<String, dynamic> j) => LoadingSheet(
    id: j['id'] as String,
    number: j['manifestNumber'] as String? ?? '',
    status: j['status'] as String? ?? '',
    bookingBranchId: j['bookingBranchId'] as String? ?? '',
    deliveryBranchId: jStr(j['deliveryBranchId']),
    deliveryMode: jStr(j['deliveryMode']),
    shipmentCount: jInt(j['shipmentCount']) ?? 0,
    totalPackages: jInt(j['totalPackages']) ?? 0,
    totalWeight: jNum(j['totalWeight']),
    createdAt: jTime(j['createdAt']),
    dispatchedAt: jTime(j['dispatchedAt']),
    vehicleId: jStr(j['vehicleId']),
    driverUserId: jStr(j['driverUserId']),
    driverName: jStr(j['driverName']),
    driverMobile: jStr(j['driverMobile']),
    remarks: jStr(j['remarks']),
    outScannedCount: jInt(j['outScannedCount']),
    pickupToHub: j['pickupToHub'] == true,
    pickupFromName: jStr(j['pickupFromName']),
  );
}

/// A manifest's From: a pickup manifest's customers when the server named them, else its branch.
String? manifestFrom(String? pickupFromName, String? bookingBranchId, Map<String, Branch> branches) {
  final customers = pickupFromName?.trim() ?? '';
  return customers.isNotEmpty ? customers : branches[bookingBranchId]?.label;
}

/// Statuses a shipment can be loaded from (`ShipmentStatus`).
const loadableStatuses = {'BOOKED', 'READY_FOR_MANIFEST'};

final loadingSheetRepositoryProvider = Provider<LoadingSheetRepository>(
  (ref) => LoadingSheetRepository(ref.watch(apiClientProvider)),
);

class LoadingSheetRepository {
  LoadingSheetRepository(this._api);

  final ApiClient _api;

  Future<PageResponse<LoadingSheet>> list({required String branchId, required String status, int page = 0}) => _api.get(
    '/api/v1/manifests',
    query: {
      'bookingBranchId': branchId,
      'status': status,
      'flowType': 'STANDARD',
      'page': page,
      'size': 20,
      'sort': 'createdAt,desc',
    },
    parse: (d) => PageResponse.fromJson(jMap(d), LoadingSheet.fromJson),
  );

  Future<LoadingSheet> byId(String id) =>
      _api.get('/api/v1/manifests/$id', parse: (d) => LoadingSheet.fromJson(jMap(d)));

  Future<List<ShipmentSummary>> shipmentsOf(String id) =>
      _api.get('/api/v1/manifests/$id/shipments', parse: (d) => jList(d).map(ShipmentSummary.fromJson).toList());

  Future<void> removeShipment(String manifestId, String shipmentId) =>
      _api.delete('/api/v1/manifests/$manifestId/shipments/$shipmentId', parse: (_) {});

  /// Everything waiting at [branchId] to go on a manifest, as on the web
  /// Manifest Creation page: routed or not, the lane check happens on create.
  Future<List<ShipmentSummary>> stock({required String branchId}) => _api.getAll(
    '/api/v1/shipments',
    query: {
      'currentLocationId': branchId,
      'status': loadableStatuses.toList(),
      'flowType': 'STANDARD',
      // Parcels still at the customer never go on a normal manifest.
      'awaitingPickup': false,
      'sort': 'createdDate,asc',
    },
    parseItem: ShipmentSummary.fromJson,
  );

  /// Parcels [hubId] booked at the customer, still to be picked up. Filtered again here: a server
  /// without the feature ignores `awaitingPickup` and would answer with every booking of the hub.
  Future<List<ShipmentSummary>> awaitingPickup({required String hubId}) async {
    final list = await _api.getAll(
      '/api/v1/shipments',
      query: {
        'bookingBranchId': hubId,
        'status': 'BOOKED',
        'awaitingPickup': true,
        'flowType': 'STANDARD',
        'sort': 'createdDate,asc',
      },
      parseItem: ShipmentSummary.fromJson,
    );
    return list.where((s) => s.awaitingPickup && s.manifestId == null).toList();
  }

  /// "Pickup to my hub": from [hubId]'s customers to [hubId]. The server dispatches it at once.
  /// Driver and vehicle are optional. Not idempotent, as [create].
  Future<LoadingSheet> createPickup({
    required String hubId,
    required List<String> shipmentIds,
    String driverName = '',
    String driverMobile = '',
    String? vehicleId,
    num? hireCharge,
  }) => _api.post(
    '/api/v1/manifests',
    body: {
      'bookingBranchId': hubId,
      'deliveryBranchId': hubId,
      'deliveryMode': 'BRANCH_DELIVERY',
      'shipmentIds': shipmentIds,
      'hubTransfer': false,
      'pickupToHub': true,
      'flowType': 'STANDARD',
      if (driverName.trim().isNotEmpty) 'driverName': driverName.trim(),
      if (driverMobile.trim().isNotEmpty) 'driverMobile': driverMobile.trim(),
      'vehicleId': ?vehicleId,
      'hireCharge': ?hireCharge,
    },
    parse: (d) => LoadingSheet.fromJson(jMap(d)),
  );

  /// Not idempotent: never call twice for one selection without checking the
  /// outcome of the first call.
  Future<LoadingSheet> create({
    required String branchId,
    required Branch destination,
    required List<String> shipmentIds,
    required String driverName,
    required String driverMobile,
    required String vehicleId,
    num? hireCharge,
    List<String> outScannedShipmentIds = const [],
  }) => _api.post(
    '/api/v1/manifests',
    body: {
      'bookingBranchId': branchId,
      'deliveryBranchId': destination.id,
      'deliveryMode': 'BRANCH_DELIVERY',
      'destinationCity': null,
      'shipmentIds': shipmentIds,
      'hubTransfer': destination.isHub,
      'flowType': 'STANDARD',
      'driverName': driverName.trim(),
      'driverMobile': driverMobile.trim(),
      'vehicleId': vehicleId,
      'hireCharge': ?hireCharge,
      if (outScannedShipmentIds.isNotEmpty) 'outScannedShipmentIds': outScannedShipmentIds,
    },
    parse: (d) => LoadingSheet.fromJson(jMap(d)),
  );
}

/// Where a shipment must go next (a crossing hop or its delivery branch), or
/// null when the sender decides.
String? fixedStop(ShipmentSummary s) => s.nextLocationId ?? s.deliveryBranchId;

/// Picked shipments already routed somewhere other than [destinationId]; they
/// block create, as on the web page. Empty until a destination is chosen.
List<ShipmentSummary> wrongLane(Iterable<ShipmentSummary> picked, String? destinationId) {
  if (destinationId == null) return const [];
  return picked.where((s) {
    final stop = fixedStop(s);
    return stop != null && stop != destinationId;
  }).toList();
}

/// The tag shown after a destination's name in the Delivery Vendor picker.
String destinationKind(String? branchType) => switch (branchType) {
  'HUB' => 'Hub',
  'CP' => 'CP',
  'PICKUP_DELIVERY_PARTNER' => 'Vendor',
  _ => 'Branch',
};

final _driverMobile = RegExp(r'^[0-9+\- ]{7,20}$');

/// Same rule as the web form.
bool validDriverMobile(String v) => _driverMobile.hasMatch(v.trim());

String? driverNameError(String v) {
  if (v.trim().isEmpty) return 'Enter the driver name.';
  if (v.trim().length > 120) return 'Up to 120 characters.';
  return null;
}
