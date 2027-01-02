/// Edit Shipment for hub logins: what staff change (parties and, with one item, the parcel)
/// and the full-replacement body `PUT /api/v1/shipments/{id}` needs.
///
/// The server replaces the whole shipment, so every field the screen does not show is sent
/// back as booked, the same way the website's Edit Shipment does: nothing is wiped.
library;

import 'dart:math';

class ShipmentEdit {
  const ShipmentEdit({
    required this.senderName,
    required this.senderAddress,
    required this.senderContact,
    required this.receiverName,
    required this.receiverAddress,
    required this.receiverContact,
    this.pieces,
    this.weight,
    this.declared,
  });

  final String senderName;
  final String senderAddress;
  final String senderContact;
  final String receiverName;
  final String receiverAddress;
  final String receiverContact;

  /// Used only when [canEditParcel]; otherwise the items go back as booked.
  final int? pieces;
  final num? weight;
  final num? declared;
}

List<Map<String, dynamic>> _items(Map<String, dynamic> raw) => [
  for (final i in (raw['items'] as List?) ?? const [])
    if (i is Map) Map<String, dynamic>.from(i),
];

/// Pieces, weight and value can be edited here only for a shipment with one item row; with
/// several rows the split between them is unknown, so they stay as booked.
bool canEditParcel(Map<String, dynamic> raw) => _items(raw).length == 1;

/// `x || null` as the website writes it: blank, zero and false become null.
Object? _orNull(Object? v) => switch (v) {
  null || false || '' => null,
  final num n when n == 0 => null,
  _ => v,
};

Map<String, dynamic> _itemRequest(Map<String, dynamic> i, Map<String, String> invoiceNoById) => {
  'itemName': i['itemName'],
  'quantity': i['quantity'],
  'weight': i['weight'],
  'lengthCm': i['lengthCm'],
  'widthCm': i['widthCm'],
  'heightCm': i['heightCm'],
  'declaredValue': i['declaredValue'],
  'fragile': i['fragile'] == true,
  'dangerousGoods': i['dangerousGoods'] == true,
  // GST data round-trips, so saving never wipes what the E-Way Bill needs.
  'hsnCode': i['hsnCode'],
  'quantityUnit': i['quantityUnit'],
  'taxableValue': i['taxableValue'],
  'cgstRate': i['cgstRate'],
  'sgstRate': i['sgstRate'],
  'igstRate': i['igstRate'],
  'cessRate': i['cessRate'],
  'invoiceNumber': invoiceNoById[i['invoiceId']],
};

/// The `UpdateShipmentRequest` for [edit] on the booked shipment [raw] (its `ShipmentResponse`).
/// [invoiceNoById] maps invoice ids to numbers (`GET /{id}/invoices`) and [charges] is the raw
/// `GET /{id}/charges`, whose Other, appointment and door charges must be sent back.
Map<String, dynamic> shipmentUpdateBody({
  required Map<String, dynamic> raw,
  required Map<String, String> invoiceNoById,
  required Map<String, dynamic> charges,
  required ShipmentEdit edit,
}) {
  final items = [for (final i in _items(raw)) _itemRequest(i, invoiceNoById)];
  if (canEditParcel(raw)) {
    items.single
      ..['quantity'] = edit.pieces ?? items.single['quantity']
      ..['weight'] = edit.weight ?? items.single['weight']
      ..['declaredValue'] = edit.declared ?? items.single['declaredValue'];
  }
  final pieces = items.fold<num>(0, (sum, i) => sum + ((i['quantity'] as num?) ?? 0));
  final value = items.fold<num>(0, (sum, i) => sum + ((i['declaredValue'] as num?) ?? 0));
  final stored = (raw['declaredValue'] as num?) ?? 0;
  final declared = value > 0 ? value : (stored > 0 ? stored : null);
  final appointment = raw['appointmentDelivery'] == true;
  String? trimmed(String s) => s.trim().isEmpty ? null : s.trim();

  return {
    'version': raw['version'],
    'pickupPincode': raw['pickupPincode'],
    'deliveryPincode': raw['deliveryPincode'],
    'senderName': edit.senderName.trim(),
    'senderAddress': edit.senderAddress.trim(),
    'senderContact': trimmed(edit.senderContact),
    'receiverName': edit.receiverName.trim(),
    'receiverAddress': edit.receiverAddress.trim(),
    'receiverContact': trimmed(edit.receiverContact),
    'serviceTypeId': raw['serviceTypeId'],
    'packageTypeId': raw['packageTypeId'],
    'paymentModeId': raw['paymentModeId'],
    'shipmentType': raw['shipmentType'],
    'bookingDate': _orNull(raw['bookingDate']),
    'declaredValue': declared,
    'numberOfPackages': pieces > 0 ? pieces.toInt() : max((raw['numberOfPackages'] as num?)?.toInt() ?? 1, 1),
    'invoiceValue': raw['invoiceValue'] != null ? declared : null,
    'remarks': _orNull(raw['remarks']),
    'otherCharges': _orNull(charges['otherCharges']),
    'items': items,
    'appointmentDelivery': _orNull(raw['appointmentDelivery']),
    'appointmentDate': appointment ? raw['appointmentDate'] : null,
    'appointmentTimeSlot': appointment ? _orNull((raw['appointmentTimeSlot'] as String?)?.trim()) : null,
    'appointmentDeliveryCharge': appointment ? _orNull(charges['appointmentDeliveryCharge']) : null,
    'insuranceApplicable': _orNull(raw['insuranceApplicable']),
    'deliveryType': raw['deliveryType'],
    // The server treats an absent value as unchanged; the stored one is sent.
    'bookedAt': raw['bookedAt'],
    'doorDeliveryCharge': raw['deliveryType'] == 'DOOR' ? _orNull(charges['doorDeliveryCharge']) : null,
  };
}
