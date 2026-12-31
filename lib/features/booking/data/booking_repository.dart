import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/api_response.dart';
import '../../shipments/data/shipment_models.dart';
import '../../masters/data/masters.dart';
import '../application/booking_draft.dart';

class CustomerHit {
  const CustomerHit({required this.id, required this.code, required this.name, this.mobile, this.type});

  final String id;
  final String code;
  final String name;
  final String? mobile;
  final String? type;

  factory CustomerHit.fromJson(Map<String, dynamic> j) => CustomerHit(
    id: j['id'] as String,
    code: j['customerCode'] as String? ?? '',
    name: j['displayName'] as String? ?? '',
    mobile: jStr(j['mobile']),
    type: jStr(j['customerType']),
  );
}

/// What a picked customer fills in as consignor or consignee (web `ConsigneeFill`).
/// [pincodeId] (an address's pincode master id) still needs looking up to its code;
/// [pincode] is already the 6-digit code (billing address).
class PartyFill {
  const PartyFill({
    required this.name,
    required this.phone,
    required this.address,
    this.pincode,
    this.pincodeId,
    this.gstin,
  });

  final String name;
  final String phone;
  final String address;
  final String? pincode;
  final String? pincodeId;
  final String? gstin;
}

/// A customer's details used to fill the consignor (Credit Client) or the consignee.
class CustomerDetail {
  const CustomerDetail({
    required this.id,
    required this.name,
    this.mobile,
    this.defaultPaymentMode,
    this.gstin,
    this.addresses = const [],
    this.billingAddress,
    this.billingPincode,
  });

  final String id;
  final String name;
  final String? mobile;
  final String? defaultPaymentMode;
  final String? gstin;

  /// Active addresses, as sent.
  final List<Map<String, dynamic>> addresses;
  final String? billingAddress;
  final String? billingPincode;

  factory CustomerDetail.fromJson(Map<String, dynamic> j) {
    final billing = [
      j['billingAddressLine1'],
      j['billingAddressLine2'],
      j['billingCity'],
      j['billingState'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(', ');
    return CustomerDetail(
      id: j['id'] as String,
      name: j['displayName'] as String? ?? '',
      mobile: jStr(j['mobile']),
      defaultPaymentMode: jStr(j['defaultPaymentMode']),
      gstin: jStr(j['gstNumber']),
      addresses: jList(j['addresses']).where((a) => a['status'] == 'ACTIVE').toList(),
      billingAddress: billing.isEmpty ? null : billing,
      billingPincode: jStr(j['billingPincode']),
    );
  }

  PartyFill _fill(String defaultKey, String usage) {
    final chosen =
        addresses.where((a) => a[defaultKey] == true).firstOrNull ??
        addresses.where((a) => a['addressUsage'] == usage || a['addressUsage'] == 'BOTH').firstOrNull;
    if (chosen != null) {
      return PartyFill(
        name: name,
        phone: mobile ?? '',
        address: [
          chosen['addressLine1'],
          chosen['addressLine2'],
          chosen['landmark'],
        ].whereType<String>().where((s) => s.isNotEmpty).join(', '),
        pincodeId: jStr(chosen['pincodeId']),
        gstin: gstin,
      );
    }
    return PartyFill(
      name: name,
      phone: mobile ?? '',
      address: billingAddress ?? '',
      pincode: billingPincode,
      gstin: gstin,
    );
  }

  /// The billing pincode as a fill of its own, for an address saved without one.
  PartyFill billingPin() => PartyFill(name: name, phone: '', address: '', pincode: billingPincode);

  /// Consignor (the Credit Client): default pickup address, else any pickup / both one, else billing.
  PartyFill consignorFill() => _fill('isDefaultPickup', 'PICKUP');

  /// Consignee: default delivery address, else any delivery / both one, else billing.
  PartyFill consigneeFill() => _fill('isDefaultDelivery', 'DELIVERY');
}

/// The payment mode a Credit Client books under, from its default (as the web):
/// CREDIT → TBB, TOPAY → TO_PAY, PAID → PAID, anything else → TBB. Null without a client.
String? paymentModeIdFor(String? clientDefault, List<Option> modes) {
  if (clientDefault == null) return null;
  final codes = switch (clientDefault.toUpperCase()) {
    'TOPAY' || 'TO_PAY' => const ['TO_PAY', 'TOPAY'],
    'PAID' => const ['PAID'],
    _ => const ['TBB'],
  };
  return modes.where((m) => codes.contains(m.code.toUpperCase())).firstOrNull?.id;
}

/// One service type's price for the parcel as typed.
class ServicePrice {
  const ServicePrice({
    required this.service,
    this.net,
    this.error,
    this.exact = true,
    this.hidden = false,
    this.rateNotSet = false,
  });

  final Option service;

  /// Net amount the booking will charge; null when it could not be priced.
  final num? net;
  final String? error;

  /// False on a server without `POST /shipments/preview`: the price is set on booking.
  final bool exact;

  /// Priced, but the server keeps a TBB customer's amount from this user.
  final bool hidden;

  /// The credit customer has no rate for the place: it can be booked, its amount comes later.
  final bool rateNotSet;
}

/// `POST /shipments/preview`: priced by the same code as booking, nothing saved.
/// Shown as sent; the app adds nothing up itself.
class BookingPreview {
  const BookingPreview({
    required this.charges,
    this.actualWeight,
    this.volumetricWeight,
    this.chargeableWeight,
    this.destinationCity,
    this.slab,
    this.ratePerKg,
    this.ewayBillRequired = false,
    this.walletSufficient,
    this.walletAvailable,
    this.exact = true,
    this.rateNotSet = false,
  });

  final Charges charges;

  /// False when the server has no `POST /shipments/preview` yet and the app
  /// fell back to the separate freight and pricing previews: lines are an
  /// estimate and there is no net amount until booking.
  final bool exact;
  final num? actualWeight;
  final num? volumetricWeight;
  final num? chargeableWeight;
  final String? destinationCity;
  final String? slab;
  final num? ratePerKg;

  /// An E-Way Bill must be entered before booking.
  final bool ewayBillRequired;

  /// Null unless the payment mode collects at booking.
  final bool? walletSufficient;
  final num? walletAvailable;

  /// See [ServicePrice.rateNotSet].
  final bool rateNotSet;

  factory BookingPreview.fromJson(Map<String, dynamic> j) => BookingPreview(
    charges: Charges.fromJson(jMap(j['charges'])),
    actualWeight: jNum(j['actualWeight']),
    volumetricWeight: jNum(j['volumetricWeight']),
    chargeableWeight: jNum(j['chargeableWeight']),
    destinationCity: jStr(j['destinationCityName']),
    slab: jStr(j['weightSlabLabel']),
    ratePerKg: jNum(j['ratePerKg']),
    ewayBillRequired: j['ewayBillRequired'] == true,
    walletSufficient: j['walletSufficient'] as bool?,
    walletAvailable: jNum(j['walletAvailable']),
    rateNotSet: j['rateNotSet'] == true,
  );
}

/// Booking body for `POST /shipments/preview`. The server validates names and contacts but never
/// prices on them, so the preview sends fixed placeholders; `create` sends the real ones.
Map<String, dynamic> previewBody(BookingDraft draft, String branchId, {required num? ewayThreshold}) => {
  ...draft.toCreateRequest(branchId, ewayThreshold: ewayThreshold),
  'manualShipmentNumber': null,
  'senderName': 'Preview',
  'senderContact': '0000000000',
  'senderAddress': 'Preview',
  'receiverName': 'Preview',
  'receiverContact': '0000000000',
  'receiverAddress': 'Preview',
  // The price does not depend on them, and the server refuses to price half-typed ones.
  'gst': null,
  'ewayBill': null,
};

final bookingRepositoryProvider = Provider<BookingRepository>((ref) => BookingRepository(ref.watch(apiClientProvider)));

class BookingRepository {
  BookingRepository(this._api);

  final ApiClient _api;

  Future<List<CustomerHit>> searchCustomers(String query, {bool businessOnly = false}) => _api.get(
    '/api/v1/customers',
    query: {
      'search': query,
      'status': 'ACTIVE',
      if (businessOnly) 'customerType': 'BUSINESS',
      'size': 8,
      'sort': 'customerCode,asc',
    },
    parse: (d) => PageResponse.fromJson(jMap(d), CustomerHit.fromJson).content,
  );

  Future<CustomerDetail> customer(String id) =>
      _api.get('/api/v1/customers/$id', parse: (d) => CustomerDetail.fromJson(jMap(d)));

  /// A refused preview's reason: the field messages when the server sent them, else its message.
  static String _priceError(Object e) {
    if (e is! ApiException) return 'Could not price this service.';
    final fields = e.fieldErrors.map((f) => f.message).nonNulls.where((m) => m.isNotEmpty).join(' ');
    if (fields.isNotEmpty) return fields;
    return e.message.isNotEmpty ? e.message : 'Could not price this service.';
  }

  /// The 6-digit pincode of a filled party: its own code, else its pincode master id looked up;
  /// null when neither gives one (the caller warns).
  Future<String?> resolvePincode(PartyFill f) async {
    bool valid(String? v) => v != null && RegExp(r'^\d{6}$').hasMatch(v);
    if (valid(f.pincode)) return f.pincode;
    if (f.pincodeId == null) return null;
    try {
      final code = await _api.get(
        '/api/v1/global-masters/pincodes/${f.pincodeId}',
        parse: (d) => jStr(jMap(d)['code']),
      );
      return valid(code) ? code : null;
    } on ApiException {
      return null;
    }
  }

  /// The parcel priced under every given service: one `POST /shipments/preview` each, in parallel.
  /// Read-only on the server, so safe to repeat. A refused service keeps its server message.
  Future<List<ServicePrice>> priceServices(
    BookingDraft draft, {
    required String branchId,
    required List<Option> services,
    required num? ewayThreshold,
  }) => Future.wait([
    for (final s in services)
      _api
          .post(
            '/api/v1/shipments/preview',
            body: previewBody(draft.copyWith(serviceTypeId: s.id), branchId, ewayThreshold: ewayThreshold),
            parse: (d) => BookingPreview.fromJson(jMap(d)),
          )
          .then(
            (p) =>
                ServicePrice(service: s, net: p.charges.netAmount, hidden: p.charges.hidden, rateNotSet: p.rateNotSet),
          )
          .catchError(
            (Object e) => e is ApiException && (e.statusCode == 404 || e.statusCode == 405)
                ? ServicePrice(service: s, exact: false)
                : ServicePrice(service: s, error: _priceError(e)),
          ),
  ]);

  /// Not idempotent on the server: never call twice for one draft without
  /// checking the outcome of the first call.
  Future<ShipmentDetail> create(BookingDraft draft, {required String branchId, required num? ewayThreshold}) =>
      _api.post(
        '/api/v1/shipments',
        body: draft.toCreateRequest(branchId, ewayThreshold: ewayThreshold),
        parse: (d) => ShipmentDetail.fromJson(jMap(d)),
      );
}
