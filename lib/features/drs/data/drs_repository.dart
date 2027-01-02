import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_response.dart';
import '../../shipments/data/shipment_models.dart';

/// Per-shipment result of a bulk movement call (in-scan, out-for-delivery).
class MovementOutcome {
  const MovementOutcome({required this.reference, required this.success, this.message});

  final String reference;
  final bool success;
  final String? message;

  factory MovementOutcome.fromJson(Map<String, dynamic> j) => MovementOutcome(
    reference: j['reference'] as String? ?? '',
    success: j['success'] == true,
    message: shipmentWords(jStr(j['message'])),
  );
}

class BulkResult {
  const BulkResult({
    required this.results,
    required this.successCount,
    required this.failureCount,
    this.drsNumber,
    this.shortageTicket,
  });

  final List<MovementOutcome> results;
  final int successCount;
  final int failureCount;
  final String? drsNumber;
  final String? shortageTicket;

  factory BulkResult.fromJson(Map<String, dynamic> j) => BulkResult(
    results: jList(j['results']).map(MovementOutcome.fromJson).toList(),
    successCount: jInt(j['successCount']) ?? 0,
    failureCount: jInt(j['failureCount']) ?? 0,
    drsNumber: jStr(j['drsNumber']),
    shortageTicket: jStr(j['shortageTicketNumber']),
  );
}

class DrsRun {
  const DrsRun({
    required this.deliveryUserId,
    required this.deliveryBranchId,
    required this.runDate,
    this.drsNumber,
    this.shipmentCount = 0,
    this.deliveredCount = 0,
    this.pendingCount = 0,
    this.failedCount = 0,
  });

  final String deliveryUserId;
  final String deliveryBranchId;
  final DateTime runDate;
  final String? drsNumber;
  final int shipmentCount;
  final int deliveredCount;
  final int pendingCount;

  /// Failed attempts on this run; not counted as pending.
  final int failedCount;

  factory DrsRun.fromJson(Map<String, dynamic> j) => DrsRun(
    deliveryUserId: j['deliveryUserId'] as String,
    deliveryBranchId: j['deliveryBranchId'] as String,
    runDate: DateTime.parse(j['runDate'] as String),
    drsNumber: jStr(j['drsNumber']),
    shipmentCount: jInt(j['shipmentCount']) ?? 0,
    deliveredCount: jInt(j['deliveredCount']) ?? 0,
    pendingCount: jInt(j['pendingCount']) ?? 0,
    failedCount: jInt(j['failedCount']) ?? 0,
  );
}

class DrsRow {
  const DrsRow({
    required this.shipmentId,
    required this.trackingNumber,
    required this.status,
    this.shipmentNumber,
    this.receiverName,
    this.receiverAddress,
    this.receiverContact,
    this.paymentModeId,
    this.netAmount,
    this.deliveredAt,
    this.toCity,
  });

  final String shipmentId;
  final String trackingNumber;
  final String status;
  final String? shipmentNumber;
  final String? receiverName;
  final String? receiverAddress;
  final String? receiverContact;
  final String? paymentModeId;
  final num? netAmount;
  final DateTime? deliveredAt;
  final String? toCity;

  /// Shipment number shown to users (tracking number if there is none).
  String get displayNo => shipmentNo(shipmentNumber, trackingNumber);

  factory DrsRow.fromJson(Map<String, dynamic> j) => DrsRow(
    shipmentId: j['shipmentId'] as String,
    trackingNumber: j['trackingNumber'] as String? ?? '',
    status: j['status'] as String? ?? '',
    shipmentNumber: jStr(j['shipmentNumber']),
    receiverName: jStr(j['receiverName']),
    receiverAddress: jStr(j['receiverAddress']),
    receiverContact: jStr(j['receiverContact']),
    paymentModeId: jStr(j['paymentModeId']),
    netAmount: jNum(j['netAmount']),
    deliveredAt: jTime(j['deliveredAt']),
    toCity: jStr(j['toCity']),
  );
}

/// An incoming THC (dispatched loading sheet headed to this branch).
class IncomingSheet {
  const IncomingSheet({
    required this.id,
    required this.number,
    required this.fromBranchId,
    this.dispatchedAt,
    this.shipmentCount = 0,
    this.toReceive,
    this.pickupFromName,
  });

  final String id;
  final String number;
  final String fromBranchId;
  final DateTime? dispatchedAt;
  final int shipmentCount;

  /// Shipments still DISPATCHED (not yet received); null when they could not be read.
  final int? toReceive;

  /// The customers a "Pickup to my hub" manifest comes from.
  final String? pickupFromName;

  IncomingSheet withToReceive(int count) => IncomingSheet(
    id: id,
    number: number,
    fromBranchId: fromBranchId,
    dispatchedAt: dispatchedAt,
    shipmentCount: shipmentCount,
    toReceive: count,
    pickupFromName: pickupFromName,
  );

  factory IncomingSheet.fromJson(Map<String, dynamic> j) => IncomingSheet(
    id: j['id'] as String,
    number: j['manifestNumber'] as String? ?? '',
    fromBranchId: j['bookingBranchId'] as String? ?? '',
    dispatchedAt: jTime(j['dispatchedAt']),
    shipmentCount: jInt(j['shipmentCount']) ?? 0,
    pickupFromName: jStr(j['pickupFromName']),
  );
}

/// Which shipments a DRS can be made from, as on the web Out For Delivery page.
enum DrsSource {
  /// Received (IN_SCAN) shipments whose delivery branch is this branch.
  branch,

  /// At a hub: shipments not routed to a branch, delivered straight from the hub.
  hubDirect,
}

final drsRepositoryProvider = Provider<DrsRepository>((ref) => DrsRepository(ref.watch(apiClientProvider)));

class DrsRepository {
  DrsRepository(this._api);

  final ApiClient _api;

  // ---------------------------------------------------------------- receive

  /// Dispatched manifests headed to [branchId] that still have a shipment to receive.
  ///
  /// In-scan leaves the manifest DISPATCHED (nothing closes it), so, as on the web
  /// In Scan page, a manifest whose shipments are no longer DISPATCHED is dropped.
  /// A manifest whose shipments cannot be read is kept.
  Future<List<IncomingSheet>> incoming(String branchId) async {
    final sheets = await _dispatchedTo(branchId);
    final counted = await Future.wait(
      sheets.map((s) async {
        try {
          final shipments = await _api.get(
            '/api/v1/manifests/${s.id}/shipments',
            parse: (d) => jList(d).map(ShipmentSummary.fromJson).toList(),
          );
          return s.withToReceive(shipments.where((x) => x.status == 'DISPATCHED').length);
        } catch (_) {
          return s;
        }
      }),
    );
    return counted.where((s) => s.toReceive != 0).toList();
  }

  Future<List<IncomingSheet>> _dispatchedTo(String branchId) => _api.get(
    '/api/v1/manifests',
    query: {
      'status': 'DISPATCHED',
      'deliveryBranchId': branchId,
      'flowType': 'STANDARD',
      'size': 50,
      'sort': 'dispatchedAt,desc',
    },
    parse: (d) => PageResponse.fromJson(jMap(d), IncomingSheet.fromJson).content,
  );

  /// Marks shipments received at [branchId]. Shipments of [manifestNumber]
  /// left out are sent as missing so the server can raise a shortage ticket.
  ///
  /// With [scannedPackages] (the `<AWB>-NNN` labels scanned) the server receives a shipment
  /// of [received] only when all its packages are in the list; the rest stay Dispatched, go on
  /// the shortage ticket and the Short Shipment Report.
  Future<BulkResult> inScan({
    required String branchId,
    required List<String> received,
    String? manifestNumber,
    List<String> missing = const [],
    String? remarks,
    List<String>? scannedPackages,
  }) => _api.post(
    '/api/v1/shipment-movement/in-scan',
    body: {
      'receivingBranchId': branchId,
      'trackingNumbers': received,
      'manifestNumber': manifestNumber,
      'missingTrackingNumbers': missing,
      'scannedPackages': ?scannedPackages,
      if (remarks != null && remarks.trim().isNotEmpty) 'remarks': remarks.trim(),
    },
    parse: (d) => BulkResult.fromJson(jMap(d)),
  );

  // ---------------------------------------------------------------- DRS

  /// Shipments a DRS can take. Hub direct also lists the hub's own counter bookings still
  /// BOOKED with no manifest and no delivery branch (the server's `isWaitingAtBookingHub`, the
  /// website's second list), so a parcel booked at the hub can go out without a manifest.
  Future<List<ShipmentSummary>> readyForDelivery(String branchId, DrsSource source) async {
    Future<List<ShipmentSummary>> list(Map<String, dynamic> query) => _api.getAll(
      '/api/v1/shipments',
      query: {...query, 'sort': 'createdDate,asc'},
      parseItem: ShipmentSummary.fromJson,
    );
    switch (source) {
      case DrsSource.branch:
        return list({'deliveryBranchId': branchId, 'status': 'IN_SCAN'});
      case DrsSource.hubDirect:
        final here = {'currentLocationId': branchId, 'unassignedDeliveryBranch': true};
        final lists = await Future.wait([
          list({...here, 'status': 'READY_FOR_MANIFEST'}),
          list({...here, 'awaitingPickup': false, 'status': 'BOOKED'}),
        ]);
        final seen = <String>{};
        final merged = [
          for (final s in lists.expand((l) => l))
            if (seen.add(s.id)) s,
        ];
        // Oldest first, as each list comes; a row with no date goes last.
        final far = DateTime.utc(9999);
        final order = {for (final (i, s) in merged.indexed) s.id: i};
        int date(ShipmentSummary a, ShipmentSummary b) => (a.createdDate ?? far).compareTo(b.createdDate ?? far);
        return merged..sort(
          (a, b) => switch (date(a, b)) {
            0 => order[a.id]!.compareTo(order[b.id]!),
            final c => c,
          },
        );
    }
  }

  Future<({String maskedMobile, int expiresInMinutes})> requestOtp(String deliveryUserId) => _api.post(
    '/api/v1/shipment-movement/delivery-otp/request',
    body: {'deliveryUserId': deliveryUserId},
    parse: (d) =>
        (maskedMobile: jStr(jMap(d)['maskedMobile']) ?? '', expiresInMinutes: jInt(jMap(d)['expiresInMinutes']) ?? 5),
  );

  Future<void> verifyOtp(String deliveryUserId, String otp) => _api.post(
    '/api/v1/shipment-movement/delivery-otp/verify',
    body: {'deliveryUserId': deliveryUserId, 'otp': otp},
    parse: (_) {},
  );

  /// Creates the DRS. Not idempotent; per-shipment outcomes come back.
  Future<BulkResult> outForDelivery({
    required List<String> shipmentIds,
    required String deliveryUserId,
    String? vehicleId,
    num? fuelCost,
    num? deliveryCharge,
    num? hireCharge,
  }) => _api.post(
    '/api/v1/shipment-movement/out-for-delivery',
    body: {
      'shipmentIds': shipmentIds,
      'deliveryUserId': deliveryUserId,
      'vehicleId': vehicleId,
      'fuelCost': fuelCost,
      'deliveryCharge': deliveryCharge,
      'hireCharge': hireCharge,
    },
    parse: (d) => BulkResult.fromJson(jMap(d)),
  );

  Future<List<DrsRun>> runs({required String branchId, required DateTime from, required DateTime to}) => _api.get(
    '/api/v1/shipment-movement/drs',
    query: {'from': Fmt.apiDate(from), 'to': Fmt.apiDate(to), 'deliveryBranchId': branchId},
    parse: (d) => jList(d).map(DrsRun.fromJson).toList()..sort((a, b) => b.runDate.compareTo(a.runDate)),
  );

  Future<({String? drsNumber, List<DrsRow> rows})> runDetail(DrsRun run) => _api.get(
    '/api/v1/shipment-movement/drs/detail',
    query: {
      'deliveryUserId': run.deliveryUserId,
      'deliveryBranchId': run.deliveryBranchId,
      'runDate': Fmt.apiDate(run.runDate),
    },
    parse: (d) =>
        (drsNumber: jStr(jMap(d)['drsNumber']), rows: jList(jMap(d)['shipments']).map(DrsRow.fromJson).toList()),
  );
}
