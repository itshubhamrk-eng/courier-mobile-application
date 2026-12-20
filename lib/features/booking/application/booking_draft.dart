import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import 'gst_rules.dart';

/// Fields a lock keeps for the next parcel (the web's lock icons).
enum BookingLock {
  client,
  consignor,
  senderPincode,
  parcelType,
  pieces,
  weight,
  consignee,
  receiverPincode,
  address,
  phone,
  declared,
  invoice,
}

/// The Batch fields: locked when the screen opens.
const batchLocks = {BookingLock.client, BookingLock.consignor, BookingLock.senderPincode, BookingLock.parcelType};

enum ParcelType { document, parcel }

const _keep = Object();

/// Quick Booking's form: the Batch (kept for every parcel) and This parcel, with
/// what each lock keeps. Numbers are kept as typed text; weight is in grams.
class BookingDraft {
  const BookingDraft({
    this.clientId,
    this.clientName = '',
    this.paymentModeId,
    this.consignorName = '',
    this.consignorMobile = '',
    this.consignorAddress = '',
    this.senderPincode = '',
    this.parcelType = ParcelType.parcel,
    this.shipmentNo = '',
    this.pieces = '1',
    this.weightGrams = '',
    this.consigneeName = '',
    this.receiverPincode = '',
    this.areaId,
    this.address = '',
    this.phone = '',
    this.declared = '',
    this.invoices = const [InvoiceLine()],
    EwayInput? eway,
    this.serviceTypeId,
    this.locks = batchLocks,
    this.pickupId,
    this.pickupNo,
    // ignore: prefer_initializing_formals -- a named parameter cannot be private.
  }) : _eway = eway;

  final String? clientId;
  final String clientName;

  /// From the client's default; with no client, the PAID / TO_PAY choice.
  final String? paymentModeId;
  final String consignorName;
  final String consignorMobile;
  final String consignorAddress;
  final String senderPincode;
  final ParcelType parcelType;

  final String shipmentNo;
  final String pieces;
  final String weightGrams;
  final String consigneeName;
  final String receiverPincode;

  /// Primary area of the receiver pincode, used for freight.
  final String? areaId;
  final String address;
  final String phone;
  final String declared;
  final List<InvoiceLine> invoices;
  final EwayInput? _eway;
  final String? serviceTypeId;
  final Set<BookingLock> locks;

  /// Set when booking a vendor pickup; the shipment is linked back to it.
  final String? pickupId;
  final String? pickupNo;

  EwayInput get eway => _eway ?? EwayInput(invoiceDate: _today());

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  num get weightKg => (num.tryParse(weightGrams.trim()) ?? 0) / 1000;
  int get piecesCount => int.tryParse(pieces.trim()) ?? 0;
  num? get declaredValue => num.tryParse(declared.trim());

  bool isLocked(BookingLock k) => locks.contains(k);
  bool get allBatchLocked => locks.containsAll(batchLocks);

  BookingDraft toggleLock(BookingLock k) => copyWith(locks: isLocked(k) ? ({...locks}..remove(k)) : {...locks, k});

  BookingDraft toggleAllBatch() =>
      copyWith(locks: allBatchLocked ? ({...locks}..removeAll(batchLocks)) : {...locks, ...batchLocks});

  /// Digits only, a leading 91 / 0 dropped when that leaves 10, at most 10.
  static String cleanPhone(String raw) {
    var d = raw.replaceAll(RegExp(r'\D'), '');
    if (d.length > 10 && d.startsWith('91') && d.length == 12) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
    return d.length > 10 ? d.substring(0, 10) : d;
  }

  /// The form for the next parcel: every unlocked field cleared. The shipment number and the
  /// E-Way Bill number / HSN belong to one parcel and always clear; GSTINs follow their party's lock.
  BookingDraft afterBooking() {
    bool keep(BookingLock k) => isLocked(k);
    final e = eway;
    final keepClient = keep(BookingLock.client);
    return BookingDraft(
      clientId: keepClient ? clientId : null,
      clientName: keepClient ? clientName : '',
      paymentModeId: keepClient ? paymentModeId : null,
      consignorMobile: keepClient ? consignorMobile : '',
      consignorAddress: keepClient ? consignorAddress : '',
      consignorName: keep(BookingLock.consignor) ? consignorName : '',
      senderPincode: keep(BookingLock.senderPincode) ? senderPincode : '',
      parcelType: keep(BookingLock.parcelType) ? parcelType : ParcelType.parcel,
      pieces: keep(BookingLock.pieces) ? pieces : '1',
      weightGrams: keep(BookingLock.weight) ? weightGrams : '',
      consigneeName: keep(BookingLock.consignee) ? consigneeName : '',
      receiverPincode: keep(BookingLock.receiverPincode) ? receiverPincode : '',
      areaId: keep(BookingLock.receiverPincode) ? areaId : null,
      address: keep(BookingLock.address) ? address : '',
      phone: keep(BookingLock.phone) ? phone : '',
      declared: keep(BookingLock.declared) ? declared : '',
      invoices: keep(BookingLock.invoice) ? invoices : const [InvoiceLine()],
      eway: EwayInput(
        invoiceDate: keep(BookingLock.invoice) ? e.invoiceDate : _today(),
        consignorGstin: keepClient ? e.consignorGstin : '',
        consigneeGstin: keep(BookingLock.consignee) ? e.consigneeGstin : '',
      ),
      serviceTypeId: serviceTypeId,
      locks: locks,
    );
  }

  /// `POST /shipments` body, as the web Quick Booking sends it.
  Map<String, dynamic> toCreateRequest(String branchId, {required num? ewayThreshold}) {
    final declared = declaredValue;
    final hsn = eway.hsnCode.trim();
    final isDoc = parcelType == ParcelType.document;
    final required = ewayBillRequired(declared, ewayThreshold);
    return {
      'bookingBranchId': branchId,
      'manualShipmentNumber': shipmentNo.trim().isEmpty ? null : shipmentNo.trim(),
      'pickupPincode': senderPincode.trim(),
      'deliveryPincode': receiverPincode.trim(),
      'destinationAreaId': areaId,
      'senderName': consignorName.trim(),
      'senderAddress': consignorAddress.trim().isEmpty ? consignorName.trim() : consignorAddress.trim(),
      'senderContact': consignorMobile.trim().isEmpty ? phone.trim() : consignorMobile.trim(),
      'receiverName': consigneeName.trim(),
      'receiverAddress': address.trim(),
      'receiverContact': phone.trim(),
      'serviceTypeId': serviceTypeId,
      'paymentModeId': paymentModeId,
      'shipmentType': isDoc ? 'DOCUMENT' : 'NON_DOCUMENT',
      'declaredValue': declared,
      'invoiceValue': declared,
      'numberOfPackages': piecesCount,
      'items': [
        {
          'itemName': isDoc ? 'Document' : 'Parcel',
          'quantity': piecesCount,
          'weight': weightKg,
          'declaredValue': declared,
          'hsnCode': hsn.isEmpty ? null : hsn,
          'quantityUnit': hsn.isEmpty ? null : 'NOS',
        },
      ],
      'gst': gstBlock(invoices, eway),
      'ewayBill': ewayBillBlock(required, invoices, eway),
      'businessCustomerId': clientId,
      'invoiceNumber': invoiceNumberText(invoices),
      'deliveryType': 'DOOR',
      if (pickupId != null) 'pickupId': pickupId,
    };
  }

  BookingDraft copyWith({
    Object? clientId = _keep,
    String? clientName,
    Object? paymentModeId = _keep,
    String? consignorName,
    String? consignorMobile,
    String? consignorAddress,
    String? senderPincode,
    ParcelType? parcelType,
    String? shipmentNo,
    String? pieces,
    String? weightGrams,
    String? consigneeName,
    String? receiverPincode,
    Object? areaId = _keep,
    String? address,
    String? phone,
    String? declared,
    List<InvoiceLine>? invoices,
    EwayInput? eway,
    Object? serviceTypeId = _keep,
    Set<BookingLock>? locks,
    Object? pickupId = _keep,
    Object? pickupNo = _keep,
  }) => BookingDraft(
    clientId: clientId == _keep ? this.clientId : clientId as String?,
    clientName: clientName ?? this.clientName,
    paymentModeId: paymentModeId == _keep ? this.paymentModeId : paymentModeId as String?,
    consignorName: consignorName ?? this.consignorName,
    consignorMobile: consignorMobile ?? this.consignorMobile,
    consignorAddress: consignorAddress ?? this.consignorAddress,
    senderPincode: senderPincode ?? this.senderPincode,
    parcelType: parcelType ?? this.parcelType,
    shipmentNo: shipmentNo ?? this.shipmentNo,
    pieces: pieces ?? this.pieces,
    weightGrams: weightGrams ?? this.weightGrams,
    consigneeName: consigneeName ?? this.consigneeName,
    receiverPincode: receiverPincode ?? this.receiverPincode,
    areaId: areaId == _keep ? this.areaId : areaId as String?,
    address: address ?? this.address,
    phone: phone ?? this.phone,
    declared: declared ?? this.declared,
    invoices: invoices ?? this.invoices,
    eway: eway ?? _eway,
    serviceTypeId: serviceTypeId == _keep ? this.serviceTypeId : serviceTypeId as String?,
    locks: locks ?? this.locks,
    pickupId: pickupId == _keep ? this.pickupId : pickupId as String?,
    pickupNo: pickupNo == _keep ? this.pickupNo : pickupNo as String?,
  );
}

final bookingDraftProvider = NotifierProvider<BookingDraftController, BookingDraft>(BookingDraftController.new);

class BookingDraftController extends Notifier<BookingDraft> {
  @override
  BookingDraft build() {
    // A different user signing in starts with an empty form.
    ref.watch(sessionProvider.select((s) => s?.userId));
    return const BookingDraft();
  }

  void update(BookingDraft Function(BookingDraft d) change) => state = change(state);

  void reset() => state = const BookingDraft();
}
