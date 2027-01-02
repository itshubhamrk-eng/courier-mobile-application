import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/api_response.dart';
import '../../loading_sheet/data/loading_sheet_repository.dart';
import 'shipment_models.dart';
import '../../../core/scan_code.dart';

final shipmentRepositoryProvider = Provider<ShipmentRepository>(
  (ref) => ShipmentRepository(ref.watch(apiClientProvider)),
);

/// Everything the detail / tracking screen shows, loaded together.
class ShipmentView {
  const ShipmentView({
    required this.shipment,
    required this.history,
    this.exceptions = const [],
    this.charges,
    this.deliveryRun,
    this.pod,
    this.attempts = const [],
    this.files = const [],
    this.sheets = const [],
  });

  /// Uploaded documents, E-Way Bill document and shipment photo.
  final List<ShipmentFile> files;

  /// Loading sheets the shipment has been on (a dispatched one is its THC), newest first.
  final List<LoadingSheet> sheets;

  final ShipmentDetail shipment;

  /// Newest first.
  final List<StatusEvent> history;
  final List<ShipmentExceptionEvent> exceptions;

  /// Null when the user may not see charges or the call failed.
  final Charges? charges;
  final DeliveryRun? deliveryRun;
  final PodInfo? pod;

  /// Failed delivery attempts, oldest first.
  final List<DeliveryAttempt> attempts;
}

class ShipmentRepository {
  ShipmentRepository(this._api);

  final ApiClient _api;

  Future<PageResponse<ShipmentSummary>> list({
    required String bookingBranchId,
    String? search,
    Set<String>? statuses,
    int page = 0,
  }) => _api.get(
    '/api/v1/shipments',
    query: {
      'bookingBranchId': bookingBranchId,
      if (search != null && search.isNotEmpty) 'search': search,
      if (statuses != null && statuses.isNotEmpty) 'status': statuses.toList(),
      'page': page,
      'size': 20,
      'sort': 'createdDate,desc',
    },
    parse: (d) => PageResponse.fromJson(jMap(d), ShipmentSummary.fromJson),
  );

  /// Every shipment booked at [branchId] on [day], newest first (Bulk Label Print's list).
  Future<List<ShipmentSummary>> bookedOn(String branchId, DateTime day) => _api.getAll(
    '/api/v1/shipments',
    query: {
      'bookingBranchId': branchId,
      'bookingDateFrom': Fmt.apiDate(day),
      'bookingDateTo': Fmt.apiDate(day),
      'sort': 'createdDate,desc',
    },
    parseItem: ShipmentSummary.fromJson,
  );

  Future<ShipmentDetail> byId(String id) =>
      _api.get('/api/v1/shipments/$id', parse: (d) => ShipmentDetail.fromJson(jMap(d)));

  /// Finds a shipment from a scanned or typed value: AWB, label package id
  /// (`<AWB>-001`), a tracking link, or a shipment number (QR codes on
  /// consignment notes carry the shipment number). The server's track lookup
  /// matches AWB and package id only, so a shipment number is found through
  /// the shipment search with an exact match.
  Future<ShipmentDetail> byAwb(String awb) async {
    ApiException? notFound;
    for (final candidate in scanCandidates(awb)) {
      try {
        return await _api.get(
          '/api/v1/shipments/track/${Uri.encodeComponent(candidate)}',
          parse: (d) => ShipmentDetail.fromJson(jMap(d)),
        );
      } on ApiException catch (e) {
        if (e.kind != ApiErrorKind.notFound) rethrow;
        notFound = e;
      }
    }
    final number = scanCandidates(awb).first;
    final hits = await _api.get(
      '/api/v1/shipments',
      query: {'search': number, 'size': 5},
      parse: (d) => PageResponse.fromJson(jMap(d), ShipmentSummary.fromJson).content,
    );
    final match = hits
        .where(
          (s) =>
              s.shipmentNumber.toLowerCase() == number.toLowerCase() ||
              s.trackingNumber.toLowerCase() == number.toLowerCase(),
        )
        .firstOrNull;
    if (match == null) throw notFound ?? const ApiException(ApiErrorKind.notFound, 'Not found.');
    return byId(match.id);
  }

  /// The public tracking (`/api/v1/track`, the website's Track page): status, cities, timeline and
  /// the open detail (names, address, pincode, no charges) for any shipment of the company, at any
  /// branch. Track Shipment falls back to it when the user's own lookup may not see the shipment.
  /// The shipment has no id here, so nothing that needs the full record (print, links) can use it.
  Future<ShipmentView> publicView(String raw) async {
    ApiException? notFound;
    for (final n in scanCandidates(raw)) {
      final Map<String, dynamic> t;
      try {
        t = await _api.get('/api/v1/track/${Uri.encodeComponent(n)}', parse: (d) => jMap(d));
      } on ApiException catch (e) {
        if (e.kind != ApiErrorKind.notFound) rethrow;
        notFound = e;
        continue;
      }
      final number = jStr(t['shipmentNumber']) ?? jStr(t['trackingNumber']) ?? n;
      // Names and address are extra: the tracking alone is enough to show.
      final detail = await _api
          .get('/api/v1/track/${Uri.encodeComponent(number)}/details', parse: (d) => jMap(d))
          .catchError((_) => <String, dynamic>{});
      final events = [for (final e in jList(t['timeline'])) StatusEvent.fromJson(jMap(e))]
        ..sort((a, b) => b.at.compareTo(a.at));
      return ShipmentView(
        shipment: ShipmentDetail(
          id: '',
          shipmentNumber: jStr(t['shipmentNumber']) ?? '',
          trackingNumber: jStr(t['trackingNumber']) ?? '',
          status: jStr(t['status']) ?? '',
          raw: {
            for (final k in ['bookingDate', 'expectedDeliveryDate', 'fromCity', 'toCity', 'currentLocation']) k: t[k],
            for (final k in ['senderName', 'senderAddress', 'receiverName', 'receiverContact', 'receiverAddress'])
              k: detail[k],
            'deliveryPincode': detail['receiverPincode'],
          },
        ),
        history: events,
      );
    }
    throw notFound ?? const ApiException(ApiErrorKind.notFound, 'Not found.');
  }

  Future<List<StatusEvent>> history(String id) => _api.get(
    '/api/v1/shipments/$id/history',
    parse: (d) => jList(d).map(StatusEvent.fromJson).toList()..sort((a, b) => b.at.compareTo(a.at)),
  );

  Future<Charges> charges(String id) =>
      _api.get('/api/v1/shipments/$id/charges', parse: (d) => Charges.fromJson(jMap(d)));

  /// Raw `GET /{id}/charges`, for the charges Edit Shipment must send back.
  Future<Map<String, dynamic>> chargesRaw(String id) =>
      _api.get('/api/v1/shipments/$id/charges', parse: (d) => d is Map<String, dynamic> ? d : <String, dynamic>{});

  /// Invoice id to invoice number, for Edit Shipment's item rows.
  Future<Map<String, String>> invoiceNumbers(String id) => _api.get(
    '/api/v1/shipments/$id/invoices',
    parse: (d) => {for (final inv in jList(d)) ?jStr(inv['id']): jStr(inv['invoiceNumber']) ?? ''},
  );

  /// Full replacement (`PUT /api/v1/shipments/{id}`); see `shipmentUpdateBody`.
  Future<ShipmentDetail> update(String id, Map<String, dynamic> body) =>
      _api.put('/api/v1/shipments/$id', body: body, parse: (d) => ShipmentDetail.fromJson(jMap(d)));

  Future<DeliveryRun?> deliveryRun(String id) =>
      _api.get('/api/v1/shipments/$id/delivery-run', parse: (d) => d == null ? null : DeliveryRun.fromJson(jMap(d)));

  Future<PodInfo?> pod(String id) =>
      _api.get('/api/v1/shipments/$id/pod/verification', parse: (d) => d == null ? null : PodInfo.fromJson(jMap(d)));

  /// Failed delivery attempts, oldest first; empty when none.
  Future<List<DeliveryAttempt>> deliveryAttempts(String id) => _api.get(
    '/api/v1/shipments/$id/delivery-attempts',
    parse: (d) => jList(d).map(DeliveryAttempt.fromJson).toList(),
  );

  Future<List<ShipmentExceptionEvent>> exceptions(String id) => _api.get(
    '/api/v1/hub-operations/exceptions',
    query: {'shipmentId': id, 'size': 50},
    parse: (d) => jList(jMap(d)['content']).map(ShipmentExceptionEvent.fromJson).toList(),
  );

  Future<List<ShipmentFile>> documents(String id) => _api.get(
    '/api/v1/shipments/$id/documents',
    parse: (d) => jList(d).map(ShipmentFile.fromDocumentJson).where((f) => f.url.isNotEmpty).toList(),
  );

  Future<LoadingSheet> sheet(String manifestId) =>
      _api.get('/api/v1/manifests/$manifestId', parse: (d) => LoadingSheet.fromJson(jMap(d)));

  /// Shipment plus history (required) and the optional sections, each of which
  /// may be missing (no permission, nothing yet) without failing the screen.
  Future<ShipmentView> view(ShipmentDetail shipment, {required bool withCharges}) async {
    Future<T?> optional<T>(Future<T?> call) async {
      try {
        return await call;
      } on ApiException {
        return null;
      }
    }

    final id = shipment.id;
    final delivered = shipment.status == 'DELIVERED';
    final results = await Future.wait(<Future<Object?>>[
      history(id),
      optional(exceptions(id)),
      withCharges ? optional(charges(id)) : Future.value(),
      optional(deliveryRun(id)),
      delivered ? optional(pod(id)) : Future.value(),
      optional(deliveryAttempts(id)),
      optional(documents(id)),
    ]);
    final events = results[0]! as List<StatusEvent>;
    // Every sheet it has been on: the current one and those in its history (multi-hop).
    final sheetIds = {?shipment.s('manifestId'), for (final e in events) ?e.manifestId};
    final sheets = (await Future.wait([for (final m in sheetIds) optional(sheet(m))])).nonNulls.toList()
      ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    final eway = jMap(shipment.raw['ewayBill']);
    final files = <ShipmentFile>[
      ...?(results[6] as List<ShipmentFile>?),
      if (jStr(eway['documentUrl']) case final url?)
        ShipmentFile(label: ['E-Way Bill', ?jStr(eway['ewayBillNumber'])].join(' '), url: url, type: 'EWAY_BILL'),
      if (shipment.s('shipmentImageUrl') case final url?)
        ShipmentFile(label: 'Shipment photo', url: url, type: 'PHOTO'),
    ];
    return ShipmentView(
      shipment: shipment,
      history: events,
      exceptions: (results[1] as List<ShipmentExceptionEvent>?) ?? const [],
      charges: results[2] as Charges?,
      deliveryRun: results[3] as DeliveryRun?,
      pod: results[4] as PodInfo?,
      attempts: (results[5] as List<DeliveryAttempt>?) ?? const [],
      files: files,
      sheets: sheets,
    );
  }
}

/// Shipment screen data by id.
final shipmentViewByIdProvider = FutureProvider.autoDispose.family<ShipmentView, ({String id, bool withCharges})>((
  ref,
  arg,
) async {
  final repo = ref.watch(shipmentRepositoryProvider);
  return repo.view(await repo.byId(arg.id), withCharges: arg.withCharges);
});
