import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/format.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../auth/application/auth_controller.dart';
import '../drs/data/drs_repository.dart';
import '../loading_sheet/data/loading_sheet_repository.dart';
import '../masters/data/masters.dart';
import '../masters/data/tbb.dart';
import '../pod/data/pod_repository.dart';
import '../shipments/data/shipment_models.dart';
import '../shipments/data/shipment_repository.dart';
import '../thc/data/thc_repository.dart';
import 'pdf_documents.dart';
import '../wallet/data/wallet_models.dart';

final documentServiceProvider = Provider<DocumentService>((ref) => DocumentService(ref));

/// Gathers server data for a document and lays it out as PDF.
class DocumentService {
  DocumentService(this._ref);

  final Ref _ref;
  pw.ThemeData? _theme;

  Future<pw.ThemeData> _pdfTheme() async => _theme ??= pdfTheme(
    await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
  );

  String get _user => _ref.read(sessionProvider)?.displayName ?? 'Ambox';

  /// [withLogo] also downloads the company logo.
  Future<Letterhead> _letterhead({bool withLogo = false}) async {
    final session = _ref.read(sessionProvider);
    final fallback = Letterhead(name: session?.companyName ?? 'Courier');
    String? logoUrl;
    Letterhead l;
    try {
      l = await _ref
          .read(apiClientProvider)
          .get(
            '/api/v1/company-profile',
            parse: (d) {
              final j = jMap(d);
              logoUrl = jStr(j['logo']);
              final address = [
                j['addressLine1'],
                j['addressLine2'],
                j['city'],
                j['state'],
                j['postalCode'],
              ].whereType<String>().where((s) => s.isNotEmpty).join(', ');
              return Letterhead(
                name: jStr(j['companyName']) ?? fallback.name,
                address: address.isEmpty ? null : address,
                gstNumber: jStr(j['gstNumber']),
                mobile: jStr(j['mobile']),
                website: jStr(j['website']),
              );
            },
          );
    } on ApiException {
      l = fallback;
    }
    if (!withLogo) return l;
    return Letterhead(
      name: l.name,
      address: l.address,
      gstNumber: l.gstNumber,
      mobile: l.mobile,
      website: l.website,
      logo: await _logo(logoUrl ?? session?.companyLogo),
    );
  }

  /// The user's token goes only to our own server, never to another host a logo is stored on.
  Future<Uint8List?> _logo(String? url) async {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('/')) return _bytes(url);
    try {
      final res = await _ref
          .read(bareDioProvider)
          .get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
      return res.data == null ? null : Uint8List.fromList(res.data!);
    } on DioException {
      return null;
    }
  }

  Future<Map<String, Branch>> _branches() =>
      _ref.read(branchNamesProvider.future).catchError((_) => <String, Branch>{});

  Future<List<Option>> _paymentModes() => _ref.read(paymentModesProvider.future).catchError((_) => <Option>[]);

  Future<List<T>> _orEmpty<T>(Future<List<T>> f) async {
    try {
      return await f;
    } on ApiException {
      return <T>[];
    }
  }

  /// To-Pay freight (collected at delivery, not cash-on-delivery), as on the web THC.
  static num? _toPay(String? modeId, num? net, List<Option> modes) {
    final m = modes.where((x) => x.id == modeId).firstOrNull;
    return m != null && m.flags['collectAtDelivery'] == true && m.flags['cashOnDelivery'] != true ? net : null;
  }

  static num? _collect(String? modeId, num? net, List<Option> modes) {
    final m = modes.where((x) => x.id == modeId).firstOrNull;
    return m != null && (m.flags['collectAtDelivery'] == true || m.flags['cashOnDelivery'] == true) ? net : null;
  }

  /// Receipt for one wallet ledger entry (same fields as the web receipt).
  Future<Uint8List> walletReceipt(WalletTxn t, {String? walletNumber, String? branchName}) async => buildWalletReceipt(
    theme: await _pdfTheme(),
    letterhead: await _letterhead(),
    transactionNo: t.transactionNo,
    credit: t.isCredit,
    amount: t.amount,
    reason: t.reason,
    rows: [
      ('Receipt / Transaction No', t.transactionNo),
      ('Date & Time', Fmt.dateTime(t.createdAt)),
      ('Wallet', [?walletNumber, ?(branchName ?? t.branchName)].join(' · ')),
      ('Type', t.typeLabel ?? (t.isCredit ? 'Credit' : 'Debit')),
      ('Reason', t.reason),
      ('Payment Reference', t.paymentReference ?? '—'),
      ('Reference', t.referenceId ?? '—'),
      ('Balance After', Fmt.money(t.balanceAfter)),
      ('Created By', t.createdByName ?? '—'),
    ],
  );

  /// Labels for every package, or just the package numbers in [only].
  Future<Uint8List> label(String shipmentId, {LabelSize size = LabelSize.inch4x6, List<int>? only}) async {
    final data = await _labelData([shipmentId]);
    return buildLabels(data.single, await _pdfTheme(), size: size, only: only);
  }

  /// Every label of every shipment in [shipmentIds], in that order, as one PDF (Bulk Label Print).
  Future<Uint8List> labelsMany(List<String> shipmentIds, {LabelSize size = LabelSize.inch4x6}) async =>
      buildLabelsMany(await _labelData(shipmentIds), await _pdfTheme(), size: size);

  Future<List<LabelData>> _labelData(List<String> shipmentIds) async {
    final repo = _ref.read(shipmentRepositoryProvider);
    final results = await Future.wait<Object?>([
      _branches(),
      _paymentModes(),
      _ref.read(serviceTypesProvider.future).catchError((_) => <Option>[]),
      _letterhead(withLogo: true),
    ]);
    // A few at a time, so a long list does not fire a hundred requests at once.
    final shipments = <ShipmentDetail>[];
    for (var i = 0; i < shipmentIds.length; i += 6) {
      shipments.addAll(await Future.wait(shipmentIds.skip(i).take(6).map(repo.byId)));
    }
    final branches = results[0]! as Map<String, Branch>;
    final modes = results[1]! as List<Option>;
    final services = results[2]! as List<Option>;
    final logo = (results[3]! as Letterhead).logo;
    final company = _ref.read(sessionProvider)?.companyName ?? 'Courier';
    return [
      for (final s in shipments)
        LabelData(
          companyName: company,
          trackingNumber: s.trackingNumber,
          shipmentNumber: s.shipmentNumber,
          packages: s.n('numberOfPackages')?.toInt() ?? 1,
          bookingDate: s.t('bookingDate'),
          fromLabel: branches[s.bookingBranchId]?.label ?? s.s('fromCity'),
          toLabel: s.s('toCity'),
          toDistrict: s.s('toDistrict'),
          toPincode: s.s('deliveryPincode'),
          senderName: s.s('senderName'),
          receiverName: s.s('receiverName'),
          receiverContact: s.s('receiverContact'),
          receiverAddress: s.s('receiverAddress'),
          weight: s.n('chargeableWeight'),
          paymentMode: modes.where((m) => m.id == s.paymentModeId).firstOrNull?.name,
          serviceType: services.where((m) => m.id == s.serviceTypeId).firstOrNull?.name,
          logo: logo,
        ),
    ];
  }

  /// Web "Shipment Copy": customer, POD and office copies of one consignment.
  Future<Uint8List> shipmentCopy(String shipmentId) async {
    final api = _ref.read(apiClientProvider);
    final results = await Future.wait<Object?>([
      _ref.read(shipmentRepositoryProvider).byId(shipmentId),
      _branches(),
      _paymentModes(),
      _letterhead(withLogo: true),
      api
          .get('/api/v1/shipments/$shipmentId/charges', parse: jMap)
          .then<Map<String, dynamic>?>((v) => v)
          .catchError((_) => null, test: (e) => e is ApiException),
    ]);
    final s = results[0]! as ShipmentDetail;
    final branches = results[1]! as Map<String, Branch>;
    final modes = results[2]! as List<Option>;
    final charges = results[4] as Map<String, dynamic>?;

    final mode = modes.where((m) => m.id == s.paymentModeId).firstOrNull;
    // The web labels branches and payment modes `Name (CODE)`; a vendor by name only.
    String? branch(String? id) => switch (branches[id]) {
      final b? => branchNameWithCode(b),
      _ => null,
    };
    String withPincode(String label, String? pincode) => pincode == null ? label : '$label - $pincode';

    final amounts = copyAmounts(charges);
    final single = s.items.length == 1 ? s.items.single : null;
    final actual = s.items.isEmpty ? s.n('chargeableWeight') : s.items.fold<num>(0, (t, i) => t + (i.weight ?? 0));

    return buildShipmentCopy(
      ShipmentCopyData(
        letterhead: results[3]! as Letterhead,
        shipmentNumber: s.shipmentNumber,
        trackingNumber: s.trackingNumber,
        packages: s.n('numberOfPackages')?.toInt() ?? 1,
        bookingDate: s.t('bookingDate'),
        fromLabel: withPincode(branch(s.bookingBranchId) ?? s.s('fromCity') ?? '—', s.s('pickupPincode')),
        toLabel: withPincode(branch(s.deliveryBranchId) ?? s.s('toCity') ?? '—', s.s('deliveryPincode')),
        senderName: s.s('senderName'),
        senderAddress: s.s('senderAddress'),
        receiverName: s.s('receiverName'),
        receiverAddress: s.s('receiverAddress'),
        receiverContact: s.s('receiverContact'),
        actualWeight: actual,
        chargeableWeight: s.n('chargeableWeight'),
        volumetricWeight: s.n('volumetricWeight'),
        length: single?.length,
        width: single?.width,
        height: single?.height,
        invoiceValue: s.n('invoiceValue'),
        declaredValue: s.n('declaredValue'),
        payment: copyPayment(
          mode,
          seesTbb: seesTbbAmounts(_ref.read(sessionProvider)),
          hiddenByServer: charges?['chargesHidden'] == true || s.rateNotSet,
          modesLoaded: modes.isNotEmpty,
        ),
        totalCharges: amounts?.beforeGst,
        gst: amounts?.gst,
        netTotal: amounts?.total,
        remarks: s.s('remarks'),
        bookedBy: s.s('createdByName'),
      ),
      await _pdfTheme(),
    );
  }

  /// Loading sheet, or its THC once dispatched ([asThc]).
  Future<Uint8List> sheet(String manifestId, {required bool asThc}) async {
    final repo = _ref.read(loadingSheetRepositoryProvider);
    final results = await Future.wait<Object>([
      repo.byId(manifestId),
      repo.shipmentsOf(manifestId),
      _branches(),
      _paymentModes(),
      _letterhead(),
      if (asThc) _ref.read(thcRepositoryProvider).sheetAsThc(manifestId),
      if (asThc) _orEmpty(_ref.read(thcRepositoryProvider).vehicles()),
      if (asThc) _orEmpty(_ref.read(thcRepositoryProvider).activeUsers()),
    ]);
    final sheet = results[0] as LoadingSheet;
    final shipments = results[1] as List<ShipmentSummary>;
    final branches = results[2] as Map<String, Branch>;
    final modes = results[3] as List<Option>;
    final thc = asThc ? results[5] as ThcResult : null;
    final vehicle = asThc ? (results[6] as List<Vehicle>).where((v) => v.id == thc!.vehicleId).firstOrNull : null;
    final driver = asThc ? (results[7] as List<StaffUser>).where((u) => u.id == thc!.driverUserId).firstOrNull : null;

    return buildSheet(
      theme: await _pdfTheme(),
      letterhead: results[4] as Letterhead,
      isThc: asThc,
      number: sheet.number,
      fromLabel: sheet.fromLabel(branches) ?? '—',
      toLabel: branches[sheet.deliveryBranchId]?.label ?? '—',
      createdAt: sheet.createdAt,
      dispatchedAt: thc?.dispatchedAt,
      vehicle: vehicle?.number,
      driver: driver == null ? null : [driver.name, driver.mobile].nonNulls.join(' · '),
      expenses: thc == null
          ? const {}
          : {
              'Fuel': thc.fuelCost,
              'Driver advance': thc.driverAdvance,
              'Toll': thc.tollAmount,
              'Other': thc.otherAmount,
            },
      generatedBy: _user,
      rows: [
        for (final s in shipments)
          SheetRow(
            shipmentNumber: s.shipmentNumber,
            trackingNumber: s.trackingNumber,
            consignor: s.senderName,
            consignee: s.receiverName,
            fromCity: s.fromCity,
            toCity: s.toCity,
            bookingDate: s.bookingDate,
            packages: s.packages,
            weight: s.chargeableWeight,
            toPayAmount: _toPay(s.paymentModeId, s.netAmount, modes),
          ),
      ],
    );
  }

  Future<Uint8List> drs(DrsRun run) async {
    final results = await Future.wait<Object>([
      _ref.read(drsRepositoryProvider).runDetail(run),
      _branches(),
      _paymentModes(),
      _letterhead(),
      _orEmpty(_ref.read(thcRepositoryProvider).activeUsers()),
    ]);
    final detail = results[0] as ({String? drsNumber, List<DrsRow> rows});
    final modes = results[2] as List<Option>;
    final partner = (results[4] as List<StaffUser>).where((u) => u.id == run.deliveryUserId).firstOrNull;
    return buildDrs(
      theme: await _pdfTheme(),
      letterhead: results[3] as Letterhead,
      number: detail.drsNumber ?? run.drsNumber ?? 'DRS',
      branchLabel: (results[1] as Map<String, Branch>)[run.deliveryBranchId]?.label ?? '—',
      partner: partner == null ? '—' : [partner.name, partner.mobile].nonNulls.join(' · '),
      runDate: run.runDate,
      generatedBy: _user,
      rows: [
        for (final r in detail.rows)
          DrsDocRow(
            shipmentNumber: r.shipmentNumber ?? '',
            trackingNumber: r.trackingNumber,
            receiver: r.receiverName,
            contact: r.receiverContact,
            address: r.receiverAddress,
            payment: modes.where((m) => m.id == r.paymentModeId).firstOrNull?.name,
            collectAmount: _collect(r.paymentModeId, r.netAmount, modes),
          ),
      ],
    );
  }

  Future<Uint8List> pod(String shipmentId) async {
    final shipments = _ref.read(shipmentRepositoryProvider);
    final s = await shipments.byId(shipmentId);
    final pod = await _ref.read(podRepositoryProvider).latest(shipmentId).catchError((_) => null);
    DeliveryRun? run;
    try {
      run = await shipments.deliveryRun(shipmentId);
    } on ApiException {
      run = null;
    }
    return buildPod(
      theme: await _pdfTheme(),
      letterhead: await _letterhead(),
      trackingNumber: s.trackingNumber,
      shipmentNumber: s.shipmentNumber,
      status: s.status,
      receiverName: run?.receiverName ?? s.s('receiverName'),
      receiverAddress: s.s('receiverAddress'),
      deliveredAt: s.t('deliveredAt') ?? run?.deliveredAt,
      podStatus: pod?.status,
      drsNumber: run?.drsNumber,
      photo: await _bytes(pod?.photoUrl ?? s.s('podPhotoUrl')),
      signature: await _bytes(pod?.signatureUrl ?? s.s('podSignatureUrl')),
      generatedBy: _user,
    );
  }

  /// Downloads a POD image with the user's session; null when it cannot be read.
  Future<Uint8List?> _bytes(String? url) async {
    if (url == null) return null;
    try {
      final res = await _ref.read(dioProvider).get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
      return res.data == null ? null : Uint8List.fromList(res.data!);
    } on DioException {
      return null;
    }
  }
}

/// The payment as the copy prints it. A credit customer's amounts are left out for everyone but
/// Company Admin, also when the payment modes could not be loaded to tell.
CopyPayment copyPayment(
  Option? mode, {
  required bool seesTbb,
  required bool hiddenByServer,
  required bool modesLoaded,
}) {
  final p = CopyPayment.fromLabel(mode?.label ?? '');
  final credit = hiddenByServer || (!seesTbb && (mode == null ? !modesLoaded : isTbbMode(mode)));
  if (!credit || p.billedLater) return p;
  return CopyPayment(mode == null ? '' : 'CREDIT', billedLater: true);
}

/// The shipment copy's three amounts, null when the charges could not be read. The server's net
/// amount already includes other, appointment, door-delivery, To-Pay and DOD/COD charges, so it
/// is the total to print as it stands.
({num beforeGst, num gst, num total})? copyAmounts(Map<String, dynamic>? charges) {
  if (charges == null) return null;
  final total = jNum(charges['netAmount']) ?? 0;
  final gst = jNum(charges['gstAmount']) ?? 0;
  return (beforeGst: total - gst, gst: gst, total: total);
}
