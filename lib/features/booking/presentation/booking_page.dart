import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/format.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/result_animation.dart';
import '../../../core/widgets/scanner_page.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../documents/document_page.dart';
import '../../masters/data/masters.dart';
import '../../masters/data/tbb.dart';
import '../../shell/branch_header.dart';
import '../../shipments/data/shipment_models.dart';
import '../../vendor/data/vendor_repository.dart';
import '../application/booking_draft.dart';
import '../application/gst_rules.dart';
import '../application/on_behalf.dart';
import '../data/booking_repository.dart';
import 'on_behalf_field.dart';
import 'quick_fields.dart';

final _sixDigits = RegExp(r'^\d{6}$');
final _digits = [FilteringTextInputFormatter.digitsOnly];

/// Kilograms to the gram: up to 5 digits and 3 decimals. Anything else leaves the box as it was.
final _kg = [
  TextInputFormatter.withFunction((old, next) => RegExp(r'^\d{0,5}(\.\d{0,3})?$').hasMatch(next.text) ? next : old),
];

/// Quick Booking (web `/shipments/quick`): one scroll, a Batch kept for every parcel and This parcel,
/// the server's price for each active service, Book / Book and print.
class BookingPage extends ConsumerStatefulWidget {
  const BookingPage({super.key});

  @override
  ConsumerState<BookingPage> createState() => _BookingPageState();
}

/// The text fields, in the order the keyboard and "Required" walk them.
enum _F {
  client,
  consignor,
  senderPincode,
  consignorAddress,
  shipmentNo,
  pieces,
  weight,
  consignee,
  receiverPincode,
  phone,
  address,
  declared,
  ewayNo,
  hsn,
  consignorGstin,
  consigneeGstin,
}

class _BookingPageState extends ConsumerState<BookingPage> {
  final _text = {for (final f in _F.values) f: TextEditingController()};
  final _focus = {for (final f in _F.values) f: FocusNode()};
  final _invoiceNo = <TextEditingController>[];
  final _invoiceValue = <TextEditingController>[];
  final _invoiceEway = <TextEditingController>[];
  final _gstKey = GlobalKey();

  int _booked = 0;
  bool _submitting = false;

  /// Shown under Sender Pincode after picking a client with no pincode on file.
  String? _senderWarning;

  /// The operating branch's pincode, and the picked client's: the two the app fills in by itself.
  /// Any other Sender Pincode was typed and is never replaced by a blank.
  String? _hubPincode;
  String? _clientPincode;

  /// Areas of the receiver pincode: null = not looked up, empty = none in the master.
  List<PincodeArea>? _areas;
  String? _areasPin;

  // Pricing: only the latest round counts.
  Timer? _debounce;
  int _round = 0;
  String? _wantedKey;
  String? _pricesKey;
  List<ServicePrice>? _prices;

  /// Set when a pricing round failed outright (no network, no service types).
  String? _priceError;
  ({String key, Future<List<ServicePrice>?> future})? _inflight;

  BookingDraft get _d => ref.read(bookingDraftProvider);

  void _set(BookingDraft Function(BookingDraft d) change) => ref.read(bookingDraftProvider.notifier).update(change);

  @override
  void initState() {
    super.initState();
    _syncFromDraft(_d);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _schedulePricing(_d);
      if (_d.receiverPincode.isNotEmpty) unawaited(_lookupAreas(_d.receiverPincode, keepArea: true));
      await _defaultSenderPincode();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [..._text.values, ..._invoiceNo, ..._invoiceValue, ..._invoiceEway]) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  /// Sender Pincode starts as the operating branch's pincode, as before.
  Future<void> _defaultSenderPincode() async {
    if (_d.clientId != null) _clientPincode = _d.senderPincode;
    final branchId = ref.read(sessionProvider)?.operatingBranchId;
    if (branchId == null) return;
    try {
      final pin = (await ref.read(branchNamesProvider.future))[branchId]?.postalCode;
      if (!mounted || pin == null || !_sixDigits.hasMatch(pin)) return;
      _hubPincode = pin;
      // A picked client is the consignor: the hub's pincode is never used for it.
      if (_d.clientId != null || _d.senderPincode.isNotEmpty) return;
      _set((d) => d.copyWith(senderPincode: pin));
      _syncFromDraft(_d);
    } on Object {
      // Typed by hand then.
    }
  }

  /// Puts the draft's values into the boxes (after a prefill, a pick or a booking).
  void _syncFromDraft(BookingDraft d) {
    void put(_F f, String v) {
      if (_text[f]!.text != v) _text[f]!.text = v;
    }

    put(_F.client, d.clientName);
    put(_F.consignor, d.consignorName);
    put(_F.senderPincode, d.senderPincode);
    put(_F.consignorAddress, d.consignorAddress);
    put(_F.shipmentNo, d.shipmentNo);
    put(_F.pieces, d.pieces);
    put(_F.weight, d.weight);
    put(_F.consignee, d.consigneeName);
    put(_F.receiverPincode, d.receiverPincode);
    // While typing, the box keeps "+91 98765 43210" as typed; elsewhere it shows the 10 digits.
    if (!_focus[_F.phone]!.hasFocus || BookingDraft.cleanPhone(_text[_F.phone]!.text) != d.phone) {
      put(_F.phone, d.phone);
    }
    put(_F.address, d.address);
    put(_F.declared, d.declared);
    put(_F.ewayNo, d.eway.ewayBillNumber);
    put(_F.hsn, d.eway.hsnCode);
    put(_F.consignorGstin, d.eway.consignorGstin);
    put(_F.consigneeGstin, d.eway.consigneeGstin);
    while (_invoiceNo.length < d.invoices.length) {
      _invoiceNo.add(TextEditingController());
      _invoiceValue.add(TextEditingController());
      _invoiceEway.add(TextEditingController());
    }
    while (_invoiceNo.length > d.invoices.length) {
      _invoiceNo.removeLast().dispose();
      _invoiceValue.removeLast().dispose();
      _invoiceEway.removeLast().dispose();
    }
    for (var i = 0; i < d.invoices.length; i++) {
      if (_invoiceNo[i].text != d.invoices[i].no) _invoiceNo[i].text = d.invoices[i].no;
      if (_invoiceValue[i].text != d.invoices[i].value) _invoiceValue[i].text = d.invoices[i].value;
      if (_invoiceEway[i].text != d.invoices[i].eway) _invoiceEway[i].text = d.invoices[i].eway;
    }
  }

  // ---------------------------------------------------------------- pricing

  /// What the price depends on; null until the inputs can be priced.
  static String? _priceKey(BookingDraft d) {
    if (!_sixDigits.hasMatch(d.senderPincode) || !_sixDigits.hasMatch(d.receiverPincode)) return null;
    // The server refuses a preview without a declared value above zero.
    if (d.piecesCount < 1 || d.weightKg <= 0 || (d.declaredValue ?? 0) <= 0) return null;
    return [
      d.senderPincode,
      d.receiverPincode,
      d.areaId,
      d.piecesCount,
      d.weightKg,
      d.declared,
      d.parcelType,
      d.clientId,
      d.paymentModeId,
      d.onBehalfOfBranchId,
    ].join('|');
  }

  void _schedulePricing(BookingDraft d) {
    final key = _priceKey(d);
    if (key == _wantedKey) return;
    _wantedKey = key;
    _debounce?.cancel();
    if (key == null) {
      _round++;
      setState(() {
        _prices = null;
        _pricesKey = null;
      });
      return;
    }
    if (key == _pricesKey) return;
    setState(() {});
    _debounce = Timer(const Duration(milliseconds: 500), () => _runPricing(key));
  }

  Future<List<ServicePrice>?> _runPricing(String key) {
    if (_inflight case (key: final k, future: final f) when k == key) return f;
    final round = ++_round;
    final future = () async {
      final branchId = ref.read(sessionProvider)?.operatingBranchId;
      if (branchId == null) return null;
      try {
        final services = await ref.read(serviceTypesProvider.future);
        final threshold = await _threshold();
        final prices = await ref
            .read(bookingRepositoryProvider)
            .priceServices(_forSend(_d), branchId: branchId, services: services, ewayThreshold: threshold);
        if (mounted && round == _round) {
          setState(() {
            _prices = prices;
            _pricesKey = key;
            _priceError = null;
          });
          _chooseService(prices);
        }
        return prices;
      } on Object catch (e) {
        if (mounted && round == _round) {
          setState(() {
            _prices = null;
            _pricesKey = key;
            _priceError = 'Could not price this service. ${reasonOf(e)}';
          });
        }
        return null;
      }
    }();
    _inflight = (key: key, future: future);
    return future.whenComplete(() {
      if (_inflight?.future == future) _inflight = null;
    });
  }

  Future<num?> _threshold() async {
    try {
      return (await ref.read(bookingSettingsProvider.future)).ewayBillThreshold;
    } on Object {
      return null;
    }
  }

  /// Keeps the chosen service while it is priced, else the first priced one (one active: that one).
  void _chooseService(List<ServicePrice> prices) {
    bool usable(ServicePrice p) => p.net != null || !p.exact || p.hidden || p.rateNotSet;
    final current = prices.where((p) => p.service.id == _d.serviceTypeId).firstOrNull;
    if (current != null && usable(current)) return;
    final pick = prices.where(usable).firstOrNull ?? prices.firstOrNull;
    if (pick != null) _set((d) => d.copyWith(serviceTypeId: pick.service.id));
  }

  /// The prices for the form as it is now, pricing at once if they are stale.
  Future<List<ServicePrice>?> _currentPrices() {
    final key = _priceKey(_d);
    if (key == null) return Future.value();
    if (key == _pricesKey) return Future.value(_prices);
    _debounce?.cancel();
    _wantedKey = key;
    return _runPricing(key);
  }

  // ---------------------------------------------------------------- lookups

  Future<void> _lookupAreas(String pin, {bool keepArea = false}) async {
    _areasPin = pin;
    if (!_sixDigits.hasMatch(pin)) {
      setState(() => _areas = null);
      if (!keepArea) _set((d) => d.copyWith(areaId: null));
      return;
    }
    List<PincodeArea> areas;
    try {
      areas = await ref.read(mastersRepositoryProvider).pincodeAreas(pin);
    } on ApiException {
      areas = const [];
    }
    if (!mounted || _areasPin != pin) return;
    setState(() => _areas = areas);
    final area = areas.where((a) => a.primary).firstOrNull ?? areas.firstOrNull;
    if (!keepArea || _d.areaId == null) _set((d) => d.copyWith(areaId: area?.areaId));
  }

  bool _filledByApp(String pin) => pin == _hubPincode || pin == _clientPincode;

  /// No client any more: its pincode goes with it and the hub's own is the default again.
  void _dropClient() {
    final pin = _d.senderPincode;
    final byApp = pin.isEmpty || _filledByApp(pin);
    _set(
      (d) => d.copyWith(
        clientId: null,
        clientName: '',
        paymentModeId: null,
        senderPincode: byApp ? _hubPincode ?? '' : pin,
      ),
    );
    setState(() {
      _clientPincode = null;
      _senderWarning = null;
    });
    if (_text[_F.senderPincode]!.text != _d.senderPincode) _text[_F.senderPincode]!.text = _d.senderPincode;
  }

  Future<void> _pickClient(CustomerHit hit) async {
    FocusScope.of(context).unfocus();
    final repo = ref.read(bookingRepositoryProvider);
    try {
      final c = await repo.customer(hit.id);
      final fill = c.consignorFill();
      final pin = await repo.resolvePincode(fill) ?? await repo.resolvePincode(c.billingPin());
      final modes = await ref.read(paymentModesProvider.future);
      if (!mounted) return;
      _set(
        (d) => d.copyWith(
          clientId: c.id,
          clientName: c.name,
          paymentModeId: paymentModeIdFor(c.defaultPaymentMode ?? 'CREDIT', modes),
          consignorName: fill.name,
          consignorMobile: BookingDraft.cleanPhone(fill.phone),
          consignorAddress: fill.address,
          senderPincode: pin ?? (_filledByApp(d.senderPincode) ? '' : d.senderPincode),
          eway: d.eway.consignorGstin.isEmpty && fill.gstin != null
              ? d.eway.copyWith(consignorGstin: fill.gstin)
              : d.eway,
        ),
      );
      setState(() {
        _clientPincode = pin;
        _senderWarning = pin == null ? 'No pincode on file for ${c.name} — type the Sender Pincode.' : null;
      });
      _syncFromDraft(_d);
    } on ApiException catch (e) {
      if (mounted) showFailure(context, e);
    }
  }

  Future<void> _pickConsignee(CustomerHit hit) async {
    FocusScope.of(context).unfocus();
    final repo = ref.read(bookingRepositoryProvider);
    try {
      final c = await repo.customer(hit.id);
      final fill = c.consigneeFill();
      final pin = await repo.resolvePincode(fill);
      if (!mounted) return;
      _set(
        (d) => d.copyWith(
          consigneeName: fill.name,
          address: fill.address.isEmpty ? d.address : fill.address,
          phone: fill.phone.isEmpty ? d.phone : BookingDraft.cleanPhone(fill.phone),
          receiverPincode: pin ?? d.receiverPincode,
          eway: d.eway.consigneeGstin.isEmpty && fill.gstin != null
              ? d.eway.copyWith(consigneeGstin: fill.gstin)
              : d.eway,
        ),
      );
      _syncFromDraft(_d);
      if (pin != null) await _lookupAreas(pin);
    } on ApiException catch (e) {
      if (mounted) showFailure(context, e);
    }
  }

  // ---------------------------------------------------------------- book

  /// Required fields not filled, in form order, with the box to focus.
  List<(String, _F?)> _missing(BookingDraft d) => [
    if (d.consignorName.trim().isEmpty) ('Consignor Name', _F.consignor),
    if (d.clientId == null && d.paymentModeId == null) ('Payment Mode', null),
    if (!_sixDigits.hasMatch(d.senderPincode)) ('Sender Pincode', _F.senderPincode),
    if (d.piecesCount < 1) ('Pieces', _F.pieces),
    if (d.weightKg <= 0) ('Weight', _F.weight),
    if (d.consigneeName.trim().isEmpty) ('Consignee Name', _F.consignee),
    if (!_sixDigits.hasMatch(d.receiverPincode)) ('Receiver Pincode', _F.receiverPincode),
    if (d.address.trim().isEmpty) ('Address', _F.address),
    if (d.phone.length != 10) ('Phone', _F.phone),
    if ((d.declaredValue ?? 0) <= 0) ('Declared Value', _F.declared),
  ];

  Future<void> _book({required bool print}) async {
    if (_submitting) return;
    _submitting = true;
    setState(() {});
    try {
      await _bookNow(print: print);
    } finally {
      if (mounted) setState(() => _submitting = false);
      _submitting = false;
    }
  }

  Future<void> _bookNow({required bool print}) async {
    final branchId = ref.read(sessionProvider)?.operatingBranchId;
    if (branchId == null) {
      showWarning(context, 'No branch is assigned to your login, so nothing can be booked. Ask your company admin.');
      return;
    }
    final missing = _missing(_d);
    if (missing.isNotEmpty) {
      showWarning(context, 'Required: ${missing.map((m) => m.$1).join(', ')}.');
      final first = missing.map((m) => m.$2).nonNulls.firstOrNull;
      if (first != null) _focus[first]!.requestFocus();
      return;
    }
    final threshold = await _threshold();
    if (!mounted) return;
    final d0 = _d;
    if (_gstReason(d0, threshold) != null) {
      final reasonBox = _gstKey.currentContext;
      if (reasonBox != null && reasonBox.mounted) unawaited(Scrollable.ensureVisible(reasonBox));
      return;
    }
    final prices = await _currentPrices();
    if (!mounted) return;
    final chosen = prices?.where((p) => p.service.id == _d.serviceTypeId).firstOrNull;
    if (chosen?.error case final error?) {
      showWarning(context, error);
      return;
    }
    final d = _forSend(_d);
    if (d.serviceTypeId == null) {
      showWarning(context, _priceError ?? 'No service is available for this pincode. Check the pincode or ask your admin.');
      return;
    }
    final ShipmentDetail shipment;
    try {
      shipment = await ref.read(bookingRepositoryProvider).create(d, branchId: branchId, ewayThreshold: threshold);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.outcomeUnknown) {
        // Not awaited: the buttons stop spinning while the warning is up.
        unawaited(_unknownOutcome());
      } else {
        showSubmitFailure(context, _bookError(e), title: 'Booking failed');
      }
      return;
    }
    if (d.pickupId case final pickupId?) await _linkPickup(pickupId, d.pickupNo, shipment);
    ref.invalidate(branchWalletProvider);
    if (!mounted) return;
    _set((d) => d.afterBooking());
    _syncFromDraft(_d);
    setState(() {
      _booked++;
      _senderWarning = null;
      if (_areasPin != _d.receiverPincode) {
        _areas = null;
        _areasPin = null;
      }
    });
    _focusFirstEmpty();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          // A bar with a button stays up for good unless told otherwise, over every later screen.
          persist: false,
          duration: const Duration(seconds: 6),
          content: Text('${shipment.shipmentNumber} booked${shipment.rateNotSet ? ' · Rate not set' : ''}'),
          action: SnackBarAction(
            label: 'Reprint',
            onPressed: () => openShipmentCopy(context, ref, shipment.id, shipment.shipmentNumber),
          ),
        ),
      );
    if (print) unawaited(openShipmentCopy(context, ref, shipment.id, shipment.shipmentNumber));
  }

  ApiException _bookError(ApiException e) {
    final wallet = '${e.errorCode ?? ''} ${e.message}'.toLowerCase().contains('wallet');
    if (wallet) {
      return ApiException(e.kind, 'Insufficient wallet balance — recharge the wallet or use another payment mode.');
    }
    // The message already names the wrong field; the field texts alone do not.
    return e.message.isNotEmpty ? e : ApiException(e.kind, 'Could not book this shipment.');
  }

  void _focusFirstEmpty() {
    for (final f in [_F.consignor, _F.shipmentNo, _F.weight, _F.consignee, _F.receiverPincode, _F.phone]) {
      if (_text[f]!.text.isEmpty) {
        _focus[f]!.requestFocus();
        return;
      }
    }
  }

  /// A collected pickup moves to Booked once its shipment exists. The booking stands even
  /// if this fails; the vendor is told to link it on the web.
  Future<void> _linkPickup(String pickupId, String? pickupNo, ShipmentDetail shipment) async {
    try {
      await ref
          .read(vendorRepositoryProvider)
          .linkShipment(pickupId, shipmentId: shipment.id, shipmentNo: shipment.shipmentNumber);
      ref.invalidate(pickupsProvider);
    } on ApiException catch (e) {
      if (mounted) {
        showSubmitFailure(
          context,
          ApiException(
            e.kind,
            'The shipment is booked, but pickup ${pickupNo ?? ''} was not marked booked (${e.message}). '
            'Link it from Pickup Requests on the web.',
          ),
          title: 'Pickup not linked',
        );
      }
    }
  }

  /// The request may have reached the server. Booking again could create a
  /// duplicate, so send the user to check first.
  Future<void> _unknownOutcome() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Booking not confirmed'),
      content: const Text(
        'The server did not answer in time. The shipment may or may not have been booked.\n\n'
        'Check the Bookings list before booking again, so the same shipment is not booked twice.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Stay here')),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            context.go('/bookings');
          },
          child: const Text('Open Bookings'),
        ),
      ],
    ),
  );

  /// What is sent: only a hub can book a parcel still at the customer, or on behalf of a branch.
  BookingDraft _forSend(BookingDraft d) {
    if (ref.read(atHubProvider)) return d;
    return d.atCustomer || d.onBehalfOfBranchId != null
        ? d.copyWith(atCustomer: false, onBehalfOfBranchId: null, onBehalfOfName: null)
        : d;
  }

  static String? _gstReason(BookingDraft d, num? threshold) => quickGstReason(
    required: ewayBillRequired(d.declaredValue, threshold),
    invoices: d.invoices,
    declared: d.declaredValue,
    eway: d.eway,
    threshold: threshold,
  );

  // ---------------------------------------------------------------- build

  QuickField _field(
    _F f,
    String label, {
    bool required = false,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
    int? maxLength,
    int maxLines = 1,
    String? hint,
    String? helper,
    Color? helperColor,
    Widget? trailing,
    TextInputAction action = TextInputAction.next,
    ValueChanged<String>? onSubmitted,
    required ValueChanged<String> onChanged,
  }) {
    return QuickField(
      key: ValueKey('qb-${f.name}'),
      label: label,
      controller: _text[f]!,
      focusNode: _focus[f],
      required: required,
      keyboardType: keyboard,
      inputFormatters: formatters,
      maxLength: maxLength,
      maxLines: maxLines,
      hint: hint,
      helper: helper,
      helperColor: helperColor,
      trailing: trailing,
      textInputAction: action,
      onSubmitted: onSubmitted,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(bookingDraftProvider, (_, d) => _schedulePricing(d));
    final d = ref.watch(bookingDraftProvider);
    final canBook = ref.watch(sessionProvider)?.can(Permissions.shipmentCreate) ?? false;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Booking'),
        actions: [
          if (_booked > 0)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Chip(
                label: Text('$_booked booked'),
                backgroundColor: AppColors.tint(AppColors.success),
                labelStyle: TextStyle(
                  color: AppColors.onTint(AppColors.success),
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
                side: BorderSide.none,
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      ),
      body: ResponsiveBody(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (d.pickupNo != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Booking pickup ${d.pickupNo} — the shipment is linked to it.',
                    style: const TextStyle(color: AppColors.info, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              _batch(d),
              const SizedBox(height: 12),
              _parcel(d),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _bar(d, canBook),
    );
  }

  Widget _sectionHeader(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      title,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        color: AppColors.textSecondary,
      ),
    ),
  );

  Widget _batch(BookingDraft d) {
    final modes = ref.watch(paymentModesProvider).value ?? const <Option>[];
    Option? mode(Iterable<String> codes) => modes.where((m) => codes.contains(m.code.toUpperCase())).firstOrNull;
    final paid = mode(['PAID']);
    final toPay = mode(['TO_PAY', 'TOPAY']);
    final clientMode = modes.where((m) => m.id == d.paymentModeId).firstOrNull;
    final repo = ref.read(bookingRepositoryProvider);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader('BATCH · KEPT FOR EVERY PARCEL'),
          if (ref.watch(atHubProvider))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Booked at', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  const SizedBox(height: 4),
                  QuickSegment<bool>(
                    key: const ValueKey('booked-at'),
                    options: const [(false, 'Hub'), (true, 'Customer')],
                    value: d.atCustomer,
                    onChanged: (v) => _set((d) => d.copyWith(atCustomer: v)),
                  ),
                  if (d.atCustomer)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'Parcel is still at the customer. Bring it in with a Pickup to my hub manifest.',
                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ),
                  const SizedBox(height: 10),
                  _onBehalf(d),
                ],
              ),
            ),
          _field(
            _F.client,
            'Credit client (optional)',
            hint: 'Search business customers',
            onChanged: (v) {
              if (_d.clientId != null && v != _d.clientName) _dropClient();
            },
          ),
          SuggestionList<CustomerHit>(
            controller: _text[_F.client]!,
            focusNode: _focus[_F.client]!,
            enabled: d.clientId == null,
            search: (q) => repo.searchCustomers(q, businessOnly: true),
            label: (c) => '${c.name} · ${c.code}',
            onPick: _pickClient,
          ),
          if (d.clientId == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: QuickSegment<String?>(
                options: [if (paid != null) (paid.id, 'Paid'), if (toPay != null) (toPay.id, 'To pay')],
                value: d.paymentModeId,
                onChanged: (id) => _set((d) => d.copyWith(paymentModeId: id)),
              ),
            ),
          _field(
            _F.consignor,
            'Consignor name',
            required: true,
            onChanged: (v) => _set((d) => d.copyWith(consignorName: v)),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  _F.senderPincode,
                  'Sender pincode',
                  required: true,
                  keyboard: TextInputType.number,
                  formatters: _digits,
                  maxLength: 6,
                  helper: _senderWarning,
                  helperColor: AppColors.warning,
                  onChanged: (v) {
                    if (_senderWarning != null) setState(() => _senderWarning = null);
                    _set((d) => d.copyWith(senderPincode: v));
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: QuickSegment<ParcelType>(
                  options: const [(ParcelType.document, 'Doc'), (ParcelType.parcel, 'Parcel')],
                  value: d.parcelType,
                  onChanged: (t) => _set((d) => d.copyWith(parcelType: t)),
                ),
              ),
            ],
          ),
          _field(
            _F.consignorAddress,
            'Consignor address',
            maxLines: 2,
            onChanged: (v) => _set((d) => d.copyWith(consignorAddress: v)),
          ),
          if (d.clientId != null && clientMode != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'Payment: ${clientMode.code} (from client)',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _parcel(BookingDraft d) {
    final repo = ref.read(bookingRepositoryProvider);
    final threshold = ref.watch(bookingSettingsProvider).value?.ewayBillThreshold;
    final ewayNeeded = ewayBillRequired(d.declaredValue, threshold);
    final reason = _gstReason(d, threshold);
    final areas = _areas;
    final area = areas?.where((a) => a.areaId == d.areaId).firstOrNull;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader('THIS PARCEL'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 4,
                child: _field(
                  _F.shipmentNo,
                  'Shipment no',
                  hint: 'Auto',
                  maxLength: 30,
                  trailing: IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Scan',
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    onPressed: () async {
                      final code = await ScannerPage.scan(context, title: 'Scan shipment no');
                      if (code == null || !mounted) return;
                      final v = code.trim().length > 30 ? code.trim().substring(0, 30) : code.trim();
                      _text[_F.shipmentNo]!.text = v;
                      _set((d) => d.copyWith(shipmentNo: v));
                    },
                  ),
                  onChanged: (v) => _set((d) => d.copyWith(shipmentNo: v)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: _field(
                  _F.pieces,
                  'Pieces',
                  required: true,
                  keyboard: TextInputType.number,
                  formatters: _digits,
                  maxLength: 4,
                  onChanged: (v) => _set((d) => d.copyWith(pieces: v)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: _field(
                  _F.weight,
                  'Weight kg',
                  required: true,
                  keyboard: const TextInputType.numberWithOptions(decimal: true),
                  formatters: _kg,
                  onChanged: (v) => _set((d) => d.copyWith(weight: v)),
                ),
              ),
            ],
          ),
          _field(
            _F.consignee,
            'Consignee name',
            required: true,
            onChanged: (v) => _set((d) => d.copyWith(consigneeName: v)),
          ),
          SuggestionList<CustomerHit>(
            controller: _text[_F.consignee]!,
            focusNode: _focus[_F.consignee]!,
            search: (q) => repo.searchCustomers(q, businessOnly: true),
            label: (c) => '${c.name} · ${c.code}',
            onPick: _pickConsignee,
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  _F.receiverPincode,
                  'Receiver pincode',
                  required: true,
                  keyboard: TextInputType.number,
                  formatters: _digits,
                  maxLength: 6,
                  helper: !_sixDigits.hasMatch(d.receiverPincode) || areas == null
                      ? null
                      : area != null
                      ? '✓ ${area.label}'
                      : areas.isEmpty
                      ? 'No areas found for this pincode.'
                      : null,
                  helperColor: area != null ? AppColors.success : AppColors.warning,
                  onChanged: (v) {
                    _set((d) => d.copyWith(receiverPincode: v));
                    unawaited(_lookupAreas(v));
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _field(
                  _F.phone,
                  'Phone',
                  required: true,
                  keyboard: TextInputType.phone,
                  maxLength: 16,
                  onChanged: (v) => _set((d) => d.copyWith(phone: BookingDraft.cleanPhone(v))),
                ),
              ),
            ],
          ),
          _field(
            _F.address,
            'Address',
            required: true,
            maxLines: 2,
            onChanged: (v) => _set((d) => d.copyWith(address: v)),
          ),
          _field(
            _F.declared,
            'Declared value ₹',
            required: true,
            keyboard: const TextInputType.numberWithOptions(decimal: true),
            formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            maxLength: 12,
            action: TextInputAction.done,
            onSubmitted: (_) => _book(print: true),
            onChanged: (v) => _set((d) => d.copyWith(declared: v)),
          ),
          _invoices(d, threshold),
          if (ewayNeeded) _eway(d, threshold!),
          if (reason != null)
            Padding(
              key: _gstKey,
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(reason, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _onBehalf(BookingDraft d) {
    final branches = ref.watch(branchNamesProvider).value ?? const <String, Branch>{};
    final hubName = branches[ref.watch(sessionProvider)?.operatingBranchId]?.name ?? '';
    final hub = hubName.isEmpty ? 'the hub' : hubName;
    final name = d.onBehalfOfName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OnBehalfField(
          options: onBehalfOptions(branches.values),
          selectedName: name,
          onChanged: (b) =>
              _set((d) => d.copyWith(onBehalfOfBranchId: b?.id, onBehalfOfName: b == null ? null : onBehalfLabel(b))),
        ),
        if (name != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              onBehalfNote(branches[d.onBehalfOfBranchId]?.name ?? name, hub),
              style: const TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }

  Widget _invoices(BookingDraft d, num? threshold) {
    void setLine(int i, InvoiceLine line) {
      final list = [...d.invoices]..[i] = line;
      final sum = invoiceTotal(list);
      _set((d) => d.copyWith(invoices: list, declared: sum > 0 ? _plain(sum) : null));
      if (sum > 0) _text[_F.declared]!.text = _plain(sum);
    }

    return Column(
      children: [
        for (var i = 0; i < d.invoices.length && i < _invoiceNo.length; i++) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: QuickField(
                  key: ValueKey('qb-invoiceNo-$i'),
                  label: 'Invoice no',
                  controller: _invoiceNo[i],
                  maxLength: invoiceTextMax,
                  onChanged: (v) => setLine(i, d.invoices[i].copyWith(no: v)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: QuickField(
                  key: ValueKey('qb-invoiceValue-$i'),
                  label: 'Value ₹',
                  controller: _invoiceValue[i],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  maxLength: 12,
                  onChanged: (v) => setLine(i, d.invoices[i].copyWith(value: v)),
                ),
              ),
              ExcludeFocus(
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: i == d.invoices.length - 1 ? 'Add invoice' : 'Remove invoice',
                  icon: Icon(
                    i == d.invoices.length - 1 ? Icons.add_circle_outline : Icons.close,
                    color: i == d.invoices.length - 1 ? AppColors.primary : AppColors.textSecondary,
                  ),
                  onPressed: () {
                    final list = i == d.invoices.length - 1
                        ? [...d.invoices, const InvoiceLine()]
                        : ([...d.invoices]..removeAt(i));
                    _set((d) => d.copyWith(invoices: list));
                    setState(() => _syncFromDraft(_d));
                  },
                ),
              ),
            ],
          ),
          QuickField(
            key: ValueKey('qb-invoiceEway-$i'),
            label: 'E-Way Bill No',
            controller: _invoiceEway[i],
            required: invoiceNeedsEway(d.invoices[i], threshold),
            keyboardType: TextInputType.number,
            inputFormatters: _digits,
            maxLength: 14,
            onChanged: (v) => _set((d) => d.copyWith(invoices: [...d.invoices]..[i] = d.invoices[i].copyWith(eway: v))),
          ),
        ],
      ],
    );
  }

  static String _plain(num v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(2);

  Widget _eway(BookingDraft d, num threshold) {
    final e = d.eway;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 2),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Above ${Fmt.money(threshold).replaceAll('.00', '')} · E-Way Bill needed. '
              'Blank number = made after booking.',
              style: const TextStyle(fontSize: 12, color: AppColors.warning, fontWeight: FontWeight.w600),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  _F.ewayNo,
                  'E-Way Bill no',
                  keyboard: TextInputType.number,
                  formatters: _digits,
                  maxLength: 14,
                  onChanged: (v) => _set((d) => d.copyWith(eway: d.eway.copyWith(ewayBillNumber: v))),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      backgroundColor: AppColors.surface,
                    ),
                    icon: const Icon(Icons.event, size: 16),
                    label: Text(DateFormat('d MMM yyyy').format(e.invoiceDate)),
                    onPressed: () async {
                      final now = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: e.invoiceDate,
                        firstDate: now.subtract(const Duration(days: 365)),
                        lastDate: now,
                      );
                      if (picked != null) _set((d) => d.copyWith(eway: d.eway.copyWith(invoiceDate: picked)));
                    },
                  ),
                ),
              ),
            ],
          ),
          _field(
            _F.hsn,
            'HSN code',
            required: e.ewayBillNumber.trim().isEmpty,
            keyboard: TextInputType.number,
            formatters: _digits,
            maxLength: 8,
            onChanged: (v) => _set((d) => d.copyWith(eway: d.eway.copyWith(hsnCode: v))),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  _F.consignorGstin,
                  'Consignor GSTIN',
                  maxLength: 15,
                  onChanged: (v) => _set((d) => d.copyWith(eway: d.eway.copyWith(consignorGstin: v.toUpperCase()))),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _field(
                  _F.consigneeGstin,
                  'Consignee GSTIN',
                  maxLength: 15,
                  onChanged: (v) => _set((d) => d.copyWith(eway: d.eway.copyWith(consigneeGstin: v.toUpperCase()))),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bar(BookingDraft d, bool canBook) {
    final services = ref.watch(serviceTypesProvider).value ?? const <Option>[];
    final service =
        services.where((s) => s.id == d.serviceTypeId).firstOrNull ?? (services.length == 1 ? services.single : null);
    final key = _priceKey(d);
    final priced = key != null && key == _pricesKey;
    final price = priced ? _prices?.where((p) => p.service.id == service?.id).firstOrNull : null;
    final hidden = (price?.hidden ?? false) || ref.watch(tbbHiddenProvider)(d.paymentModeId);
    final showsPrice = priced && price?.net != null && !hidden && !price!.rateNotSet;
    final String status;
    Color statusColor = AppColors.textPrimary;
    if (key == null) {
      status = 'Enter the receiver pincode, weight and declared value to see the price';
      statusColor = AppColors.textSecondary;
    } else if (!priced) {
      status = 'Calculating price…';
      statusColor = AppColors.textSecondary;
    } else if (_priceError != null) {
      status = _priceError!;
      statusColor = AppColors.danger;
    } else if (price == null || !price.exact) {
      status = 'Price is set on booking';
      statusColor = AppColors.textSecondary;
    } else if (price.error != null) {
      status = price.error!;
      statusColor = AppColors.danger;
    } else if (price.rateNotSet) {
      status = 'Rate not set — amount is added later';
      statusColor = AppColors.warning;
    } else if (hidden) {
      status = 'Credit customer (TBB)';
      statusColor = AppColors.textSecondary;
    } else {
      status = Fmt.money(price.net);
    }
    final serviceLabel = service == null
        ? null
        : [service.name, if (service.daysLabel.isNotEmpty) service.daysLabel].join(' · ');
    return Material(
      color: AppColors.surface,
      shape: const Border(top: BorderSide(color: AppColors.border)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (services.length > 1) _serviceCards(d, services, priced ? _prices : null, hidden: hidden),
              Row(
                children: [
                  if (serviceLabel != null)
                    Text(serviceLabel, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status,
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: showsPrice ? 17 : 12,
                        fontWeight: showsPrice ? FontWeight.w700 : FontWeight.w400,
                        color: statusColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!canBook)
                const Text('You do not have permission to book shipments.', textAlign: TextAlign.center)
              else
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: () => _book(print: false),
                        child: _submitting
                            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Book'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: () => _book(print: true),
                        child: _submitting
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onAccent),
                              )
                            : const Text('Book and print'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Two or more active services: one card each with its price.
  Widget _serviceCards(BookingDraft d, List<Option> services, List<ServicePrice>? prices, {required bool hidden}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            for (final s in services)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Builder(
                    builder: (_) {
                      final p = prices?.where((p) => p.service.id == s.id).firstOrNull;
                      final selected = s.id == d.serviceTypeId;
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: p?.error != null ? null : () => _set((d) => d.copyWith(serviceTypeId: s.id)),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: selected ? AppColors.primaryLight : AppColors.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: selected ? AppColors.primary : AppColors.border, width: 1.5),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                              Text(
                                p == null
                                    ? s.daysLabel
                                    : p.error != null
                                    ? 'Not available to ${d.receiverPincode}'
                                    : p.rateNotSet
                                    ? 'Rate not set'
                                    : p.net != null && !hidden
                                    ? Fmt.money(p.net)
                                    : s.daysLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: p?.error != null ? AppColors.danger : AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      );
}
