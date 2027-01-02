import '../../../core/scan_sound.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/format.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/scan_code.dart';
import '../../../core/storage/secure_store.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/result_animation.dart';
import '../../../core/widgets/scanner_page.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/session.dart';
import '../../masters/data/masters.dart';
import '../../quick_scan/data/package_tally.dart';
import '../../quick_scan/presentation/package_label_list.dart';
import '../../quick_scan/data/quick_scan_repository.dart';
import '../../quick_scan/data/short_note.dart';
import '../../quick_scan/presentation/short_note_dialog.dart';
import '../../shipments/data/shipment_models.dart';
import '../../shipments/data/shipment_repository.dart';
import '../../thc/data/thc_repository.dart';
import '../../thc/presentation/hired_vehicle.dart';
import '../../vendor/data/vendor_repository.dart';
import '../data/loading_sheet_repository.dart';
import '../data/manifest_scan_session.dart';
import 'loading_sheets_page.dart';
import 'manifest_panel.dart';
import 'manifest_scan_widgets.dart';

/// Staff who may dispatch make the list and send the truck on one screen, named for both.
String manifestCreateLabel(Session? session) =>
    (session?.can(Permissions.manifestDispatch) ?? false) ? 'Manifest & Dispatch' : 'Manifest Create';

/// What Create and dispatch sends once the manifest exists; read before the form is cleared.
typedef _Trip = ({
  String vehicleId,
  String driverName,
  String driverMobile,
  DateTime? departure,
  num? fuel,
  num? advance,
  num? toll,
  num? other,
});

/// Manifest Create: "Vendor, driver and vehicle" (Delivery Vendor, driver, vehicle) first,
/// then the scan box and everything waiting here. Camera scans also count as out scan
/// (see [ManifestScanSession]). With MANIFEST_DISPATCH it is Manifest & Dispatch: optional
/// trip details and Create and dispatch, which dispatches right after the create.
///
/// A pickup / delivery partner login loads by scanning only: every package of a shipment must
/// be scanned (no hand ticks, no Select all, typed codes are package labels) before create.
///
/// At a hub it also makes "Pickup to my hub" manifests ([_NewLoadingSheetPageState._pickup]):
/// driver and vehicle optional, no out scan, dispatched by the server as it is created.
class NewLoadingSheetPage extends ConsumerStatefulWidget {
  const NewLoadingSheetPage({super.key});

  @override
  ConsumerState<NewLoadingSheetPage> createState() => _NewLoadingSheetPageState();
}

class _NewLoadingSheetPageState extends ConsumerState<NewLoadingSheetPage> {
  /// Waiting stock; a picked shipment moves to the top.
  List<ShipmentSummary> _stock = const [];
  final _selected = <String>{};
  bool _loading = true;
  Object? _error;
  int _generation = 0;

  /// "Pickup to my hub" (hubs only): parcels booked at the customer, brought to this hub.
  bool _pickup = false;

  final _scan = TextEditingController();
  final _scanFocus = FocusNode();
  String _filter = '';
  bool _cameraOn = false;
  int _cameraRun = 0;
  ScanFeedback? _lastScan;

  Branch? _destination;
  final _driverName = TextEditingController();
  final _driverMobile = TextEditingController();
  final _hireCharge = TextEditingController();
  String? _vehicleId;

  /// Hired vehicles added here, until the vehicle list reloads with them.
  final _addedVehicles = <Vehicle>[];

  /// Trip details for Create and dispatch; a null departure means the moment it is sent.
  DateTime? _departure;
  final _trip = {
    for (final k in ['fuel', 'advance', 'toll', 'other']) k: TextEditingController(),
  };

  /// Errors show once a create has been tried.
  bool _tried = false;
  bool _submitting = false;

  /// Why the last short note was refused, for the retry box.
  String? _shortNoteReason;

  /// What was physically scanned here; only these shipments are out-scanned on create.
  ManifestScanSession _session = ManifestScanSession();

  String get _branchId => ref.read(sessionProvider)!.operatingBranchId!;

  @override
  void initState() {
    super.initState();
    _loadStock();
    WidgetsBinding.instance.addPostFrameCallback((_) => _applyDefaultHub());
    _loadEveryPiece();
  }

  @override
  void dispose() {
    for (final c in [_scan, _driverName, _driverMobile, _hireCharge, ..._trip.values]) {
      c.dispose();
    }
    _scanFocus.dispose();
    super.dispose();
  }

  /// On by default (owner, 2027-01-02); only a switch turned off on this phone keeps it off.
  Future<void> _loadEveryPiece() async {
    // The switch is hidden without HUB_OUT_SCAN, so it does not apply there.
    if (!ref.read(quickScanAccessProvider).outScan) return;
    _session.everyPiece = true;
    final v = await ref.read(secureStoreProvider).readValue(everyPieceKey).catchError((_) => null);
    if (mounted && v == '0') setState(() => _session.everyPiece = false);
  }

  Future<void> _setEveryPiece(bool v) async {
    setState(() => _session.everyPiece = v);
    await ref.read(secureStoreProvider).writeValue(everyPieceKey, v ? '1' : '0').catchError((_) {});
  }

  /// A branch's own hub is the usual first stop, so it starts selected.
  Future<void> _applyDefaultHub() async {
    final branches = await ref.read(branchNamesProvider.future).catchError((_) => <String, Branch>{});
    final hub = branches[branches[_branchId]?.assignedHubId];
    if (mounted && _destination == null && hub != null && hub.isHub) setState(() => _destination = hub);
  }

  /// Ticks stay on shipments that are still waiting.
  Future<void> _loadStock() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(loadingSheetRepositoryProvider);
      final list = await (_pickup ? repo.awaitingPickup(hubId: _branchId) : repo.stock(branchId: _branchId));
      if (!mounted || generation != _generation) return;
      final ids = list.map((s) => s.id).toSet();
      setState(() {
        _stock = list;
        for (final id in _selected.where((id) => !ids.contains(id)).toList()) {
          _deselect(id);
        }
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  void _setPickup(bool v) {
    if (v == _pickup || _submitting) return;
    setState(() {
      _pickup = v;
      // Another list altogether: nothing ticked or scanned carries over.
      _stock = const [];
      _selected.clear();
      // Every piece is about out scan, which a pickup manifest does not have.
      _session = ManifestScanSession();
      _lastScan = null;
      _scan.clear();
      _filter = '';
      _tried = false;
    });
    if (!v) _loadEveryPiece();
    _loadStock();
  }

  void _deselect(String id) {
    _selected.remove(id);
    _session.forget(id);
  }

  List<ShipmentSummary> get _visible {
    final q = _filter.trim().toLowerCase();
    if (q.isEmpty) return _stock;
    return _stock
        .where((s) => s.shipmentNumber.toLowerCase().contains(q) || s.trackingNumber.toLowerCase().contains(q))
        .toList();
  }

  List<ShipmentSummary> get _picked => _stock.where((s) => _selected.contains(s.id)).toList();

  /// Ticks [s] and moves it to the top, so the latest scan is always in view.
  void _pick(ShipmentSummary s) {
    final already = _selected.contains(s.id);
    setState(() {
      _selected.add(s.id);
      _stock = [s, ..._stock.where((r) => r.id != s.id)];
      _scan.clear();
      _filter = '';
    });
    _tell(already ? '${s.displayNo} is already on this manifest.' : '${s.displayNo} added to manifest.', ok: true);
  }

  /// Typed results go to the result bar while the camera is open, else to a snackbar.
  void _tell(String message, {required bool ok, bool warning = false}) {
    ScanSound.play(ok: ok);
    if (_cameraOn) {
      setState(() => _lastScan = ScanFeedback(message, ok: ok));
    } else if (ok) {
      showSuccess(context, message);
    } else if (warning) {
      showWarning(context, message);
    } else {
      showFailure(context, ApiException(ApiErrorKind.validation, message));
    }
  }

  /// A partner loads by scanning only (see [NewLoadingSheetPage]).
  bool get _partner => ref.read(isVendorProvider);

  /// A hub sending out (owner, 2027-01-02): one step, Create & Dispatch. Every package label is
  /// scanned here and sent as the hub out scan with the create, so the dispatch right after needs
  /// no other scan (the server refuses a hub dispatch with a shipment not out scanned).
  /// Branches and Pickup to my hub are unchanged.
  bool get _hubSendOut => !_pickup && !_partner && ref.read(atHubProvider);

  /// Add / Enter: an exact shipment no. or AWB, else the only match, else say why not.
  /// For a partner it is a package label, counted like a camera scan.
  Future<void> _add() async {
    final raw = _scan.text.trim();
    if (raw.isEmpty || _loading) return;
    // `<shipment no.>-1`, typed off a label, is that label's package id.
    final code = asPackageId(raw, _stock.map((s) => s.scanKey));
    // A scanner gun types the label and presses Enter: for anyone whose scans count (partners,
    // hub staff who out scan), a label that names a waiting shipment is a scan, not a hand tick.
    final scanned =
        _partner ||
        (!_pickup &&
            ref.read(quickScanAccessProvider).outScan &&
            _stock.any(
              (s) => matchesScan(trackingNumber: s.trackingNumber, shipmentNumber: s.shipmentNumber, raw: code),
            ));
    if (scanned) {
      if (_partner || _hubSendOut) _session.everyPiece = true;
      final f = _cameraCode(code);
      setState(() {
        _scan.clear();
        _filter = '';
      });
      if (_cameraOn) return;
      if (f.ok) {
        showSuccess(context, f.message);
      } else {
        showFailure(context, ApiException(ApiErrorKind.validation, f.message));
      }
      return;
    }
    final rows = _visible;
    final hit =
        _stock
            .where((s) => matchesScan(trackingNumber: s.trackingNumber, shipmentNumber: s.shipmentNumber, raw: code))
            .firstOrNull ??
        (rows.length == 1 ? rows.first : null);
    if (hit != null) return _pick(hit);
    if (rows.isNotEmpty) {
      _tell('${rows.length} shipments match "$raw". Pick one from the list.', ok: false, warning: true);
      return;
    }
    setState(() {
      _scan.clear();
      _filter = '';
    });
    try {
      final detail = await ref.read(shipmentRepositoryProvider).byAwb(raw);
      if (!mounted) return;
      final s = ShipmentSummary.fromJson(detail.raw);
      if (s.awaitingPickup && s.status == 'BOOKED' && !_pickup) {
        _tell('${s.displayNo} is still at the customer. Bring it in with Pickup to my hub first.', ok: false);
        return;
      }
      final status = s.status.replaceAll('_', ' ').toLowerCase();
      _tell('${s.displayNo} is $status and not waiting here.', ok: false);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.kind == ApiErrorKind.notFound) {
        _tell('No shipment found for $raw.', ok: false);
      } else if (_cameraOn) {
        _tell(e.message, ok: false);
      } else {
        ScanSound.error();
        showFailure(context, e);
      }
    }
  }

  /// Each label from the camera strip ticks its shipment and records it as scanned.
  ScanFeedback _cameraCode(String code) {
    if (_partner || _hubSendOut) _session.everyPiece = true;
    final feedback = _session.onCode(code, _stock);
    ScanSound.of(feedback);
    final id = _session.lastAddedId;
    if (!mounted) return feedback;
    setState(() {
      _lastScan = feedback;
      if (id != null) {
        final s = _stock.firstWhere((r) => r.id == id);
        _selected.add(id);
        _stock = [s, ..._stock.where((r) => r.id != id)];
      }
    });
    return feedback;
  }

  /// Opens the camera strip; tapping again starts a fresh camera.
  void _openCamera() => setState(() {
    _cameraOn = true;
    _cameraRun++;
    _lastScan = null;
  });

  List<Vehicle> _vehicles() {
    final loaded = ref.watch(vehiclesProvider).value ?? const <Vehicle>[];
    return [...loaded, ..._addedVehicles.where((a) => !loaded.any((v) => v.id == a.id))];
  }

  Vehicle? get _vehicle => _vehicles().where((v) => v.id == _vehicleId).firstOrNull;

  void _setVehicle(String? id) => setState(() {
    _vehicleId = id;
    // A charge is agreed for one vehicle; it must not carry over to the next one picked.
    _hireCharge.clear();
  });

  /// A pickup manifest needs no driver; what is typed must still be valid.
  bool get _driverNameBad => !(_pickup && _driverName.text.trim().isEmpty) && driverNameError(_driverName.text) != null;
  bool get _driverMobileBad =>
      !(_pickup && _driverMobile.text.trim().isEmpty) && !validDriverMobile(_driverMobile.text);

  String? get _driverNameError => _tried && _driverNameBad ? driverNameError(_driverName.text) : null;
  String? get _driverMobileError => _tried && _driverMobileBad ? 'Enter a valid contact no. (7–20 digits).' : null;

  String _wrongLaneText(List<ShipmentSummary> wrong) {
    final numbers = wrong.map((s) => s.displayNo).toList();
    final shown = numbers.take(3).join(', ');
    final more = numbers.length > 3 ? ' and ${numbers.length - 3} more' : '';
    return '$shown$more ${numbers.length == 1 ? 'is' : 'are'} headed elsewhere. Untick them or choose their next stop.';
  }

  void _afterCreate() => setState(() {
    // Those shipments are on a manifest now; never offer them again if the reload fails.
    _stock = const [];
    _selected.clear();
    _session = ManifestScanSession()..everyPiece = _session.everyPiece;
    _driverName.clear();
    _driverMobile.clear();
    _hireCharge.clear();
    _vehicleId = null;
    _departure = null;
    for (final c in _trip.values) {
      c.clear();
    }
    _tried = false;
    _submitting = false;
  });

  num? _tripAmount(String k) => num.tryParse(_trip[k]!.text.trim());

  Future<void> _pickDeparture() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _departure ?? now,
      firstDate: now.subtract(const Duration(days: 7)),
      lastDate: now.add(const Duration(days: 7)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_departure ?? now));
    if (time == null || !mounted) return;
    setState(() => _departure = DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  /// The manifest exists; send the truck. A refusal or a lost answer leaves the manifest
  /// created and hands over to Manifest Finalize, which out-scans, retries or shows the THC.
  Future<void> _dispatch(LoadingSheet sheet, _Trip trip) async {
    setState(() => _submitting = true);
    try {
      await ref
          .read(thcRepositoryProvider)
          .dispatch(
            manifestId: sheet.id,
            vehicleId: trip.vehicleId,
            driverName: trip.driverName,
            driverMobile: trip.driverMobile,
            departureTime: trip.departure ?? DateTime.now(),
            fuelCost: trip.fuel,
            driverAdvance: trip.advance,
            tollAmount: trip.toll,
            otherAmount: trip.other,
          );
      if (!mounted) return;
      ref.invalidate(loadingSheetsProvider);
      showSubmitSuccess(context, 'Manifest ${sheet.number} created and dispatched.', title: 'Dispatched');
      context.pushReplacement('/thc?manifestId=${sheet.id}&done=1');
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ref.invalidate(loadingSheetsProvider);
      final open = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text('Manifest ${sheet.number} created, not dispatched'),
          content: Text(
            e.outcomeUnknown
                ? 'The server did not answer in time, so the dispatch may have gone through. '
                      'Manifest Finalize shows whether it did.'
                : '${e.message.isEmpty ? 'The dispatch was refused.' : e.message}\n\n'
                      'The manifest is saved. Fix this on Manifest Finalize and dispatch from there.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay here')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open Manifest Finalize')),
          ],
        ),
      );
      if (!mounted) return;
      if (open == true) {
        context.pushReplacement('/thc?manifestId=${sheet.id}');
      } else {
        await _loadStock();
      }
    }
  }

  /// "Pickup to my hub". The server dispatches it at once; it is then received by package scans.
  Future<void> _createPickup() async {
    final picked = _picked;
    if (_submitting || picked.isEmpty) return;
    setState(() => _tried = true);
    if (_driverNameBad || _driverMobileBad) {
      showWarning(context, 'Correct the highlighted fields first.');
      return;
    }
    final vehicle = _vehicle;
    final ok = await confirmAction(
      context,
      title: 'Create pickup manifest?',
      message:
          '${picked.length} shipments from the customer to your hub${vehicle == null ? '' : ', vehicle ${vehicle.number}'}.\n\n'
          'It is dispatched at once. When the parcels arrive, scan every package on Manifest Receive.',
      confirmLabel: 'Create',
    );
    if (!ok || !mounted) return;
    setState(() => _submitting = true);
    try {
      final sheet = await ref
          .read(loadingSheetRepositoryProvider)
          .createPickup(
            hubId: _branchId,
            shipmentIds: picked.map((s) => s.id).toList(),
            driverName: _driverName.text,
            driverMobile: _driverMobile.text,
            vehicleId: vehicle?.id,
            hireCharge: vehicle?.hired ?? false ? num.tryParse(_hireCharge.text.trim()) : null,
          );
      if (!mounted) return;
      ref.invalidate(loadingSheetsProvider);
      showSubmitSuccess(
        context,
        'Pickup manifest ${sheet.number} created and dispatched. Receive it on Manifest Receive.',
        title: 'Manifest created',
      );
      _afterCreate();
      await _loadStock();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      if (e.outcomeUnknown) {
        // If it was saved, its parcels are no longer waiting, so the reloaded list shows the truth.
        showWarning(context, 'No answer from the server. Parcels already on the manifest leave this list.');
      } else {
        showSubmitFailure(context, e, title: 'Manifest not created');
      }
      await _loadStock();
    }
  }

  Future<void> _create({bool dispatch = false}) async {
    if (_submitting) return;
    setState(() => _tried = true);
    final dest = _destination;
    final vehicle = _vehicle;
    final picked = _picked;
    if (picked.isEmpty ||
        dest == null ||
        vehicle == null ||
        driverNameError(_driverName.text) != null ||
        !validDriverMobile(_driverMobile.text) ||
        wrongLane(picked, dest.id).isNotEmpty) {
      showWarning(context, 'Fill in the highlighted fields first.');
      return;
    }
    final hub = _hubSendOut;
    if (_partner || hub) {
      // Every package label scanned, or the shipment does not go (a hub's hand tick is not a scan).
      final missing = [
        for (final s in picked)
          if (_session.tallyOf(s.id) case final t? when _session.isScanned(s.id))
            if (!t.complete) '${s.displayNo} (${t.scanned.length} of ${t.quantity})' else null
          else
            '${s.displayNo} (0 of ${s.packages ?? 1})',
      ].nonNulls;
      if (missing.isNotEmpty) {
        showWarning(context, 'Scan every package first: ${missing.join(', ')}.');
        return;
      }
    }
    final dispatchLabel = hub ? 'Create & Dispatch' : 'Create and dispatch';
    final ok = await confirmAction(
      context,
      title: dispatch ? '$dispatchLabel?' : 'Create manifest?',
      message: [
        '${picked.length} shipments to ${dest.label}, vehicle ${vehicle.number}.',
        if (dispatch) 'The truck is dispatched right after. This cannot be undone from the app.',
      ].join('\n\n'),
      confirmLabel: dispatch ? dispatchLabel : 'Create',
    );
    if (!ok || !mounted) return;

    // Out scan only what was scanned here, and only for staff allowed to out scan. The create
    // records every package of a listed shipment as loaded, so only fully scanned shipments go
    // with it; a partly scanned one has just its scanned labels out scanned, after the create.
    // A hub sending out has every label scanned (checked above), so all of it goes as out scanned.
    final access = ref.read(quickScanAccessProvider);
    final outScan = access.outScan;
    final outIds = outScan ? _session.outScanIds(_selected) : <String>[];
    final partial = outScan ? _session.partial(_selected) : <PackageTally>[];
    final byAwb = {for (final s in picked) s.trackingNumber: s};
    final shorts = <String, String>{}; // shipment id -> remarks for the SHORT exception
    if (outScan && access.raiseException) {
      for (final t in _session.incomplete(_selected)) {
        final s = byAwb[t.trackingNumber];
        if (s == null) continue;
        final note = await showDialog<String>(
          context: context,
          builder: (_) => ShortNoteDialog(
            tally: t,
            title: 'Short shipment out scan',
            confirmLabel: 'Out Scan short',
            showAwb: true,
          ),
        );
        if (note == null || !mounted) return; // keep scanning
        shorts[s.id] = shortRemarks(t, note, verb: 'loaded');
      }
    }

    final _Trip trip = (
      vehicleId: vehicle.id,
      driverName: _driverName.text,
      driverMobile: _driverMobile.text,
      departure: _departure,
      fuel: _tripAmount('fuel'),
      advance: _tripAmount('advance'),
      toll: _tripAmount('toll'),
      other: _tripAmount('other'),
    );
    setState(() => _submitting = true);
    try {
      final sheet = await ref
          .read(loadingSheetRepositoryProvider)
          .create(
            branchId: _branchId,
            destination: dest,
            shipmentIds: picked.map((s) => s.id).toList(),
            driverName: _driverName.text,
            driverMobile: _driverMobile.text,
            vehicleId: vehicle.id,
            hireCharge: vehicle.hired ? num.tryParse(_hireCharge.text.trim()) : null,
            outScannedShipmentIds: outIds,
          );
      if (!mounted) return;
      if (!dispatch) {
        showSubmitSuccess(
          context,
          'Manifest ${sheet.number} created. Dispatch it from Manifest Finalize.',
          title: 'Manifest created',
        );
      }
      // The backend out-scans the listed shipments all or nothing.
      final notRecorded = outIds.isNotEmpty && (sheet.outScannedCount ?? -1) < outIds.length;
      final awbOf = {for (final s in picked) s.id: s.displayNo};
      final labelNotes = <String>[];
      final labelsRecorded = await _outScanLabels(sheet.id, partial, byAwb, labelNotes);
      final failed = <String>[]; // shipment ids with a definite failure
      final unconfirmed = <String>[]; // shipment ids whose outcome is unknown
      // A short note only for a shipment whose scanned labels were recorded as out scanned.
      for (final e in shorts.entries) {
        if (!labelsRecorded.contains(e.key)) continue;
        try {
          await ref
              .read(quickScanRepositoryProvider)
              .raiseShort(shipmentId: e.key, branchId: _branchId, remarks: e.value);
        } on ApiException catch (err) {
          (err.outcomeUnknown ? unconfirmed : failed).add(e.key);
          _shortNoteReason = err.message;
        }
      }
      if (!mounted) return;
      final notes = [
        if (notRecorded) 'The out scan was not recorded. Out scan these shipments in Quick Scan.',
        ...labelNotes,
        for (final t in partial)
          if (labelsRecorded.contains(byAwb[t.trackingNumber]?.id) && !shorts.containsKey(byAwb[t.trackingNumber]?.id))
            '${byAwb[t.trackingNumber]?.displayNo}: ${t.scanned.length} of ${t.quantity} packages out scanned. '
                'Out scan the rest on Manifest Finalize before dispatch.',
      ];
      if (notes.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Check this manifest'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final n in notes) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(n))],
              ),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
          ),
        );
        if (!mounted) return;
      }
      await _recoverShorts(shorts, awbOf, failed, unconfirmed);
      if (!mounted) return;
      _afterCreate();
      if (dispatch) return await _dispatch(sheet, trip);
      await _loadStock();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      if (e.outcomeUnknown) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Not confirmed'),
            content: Text(
              'The server did not answer in time. The manifest may have been created.\n\n'
              'Check Open manifests before trying again.'
              '${shorts.isEmpty ? '' : '\n\nIf the manifest was created, the short notes were not saved. Record them from the web console: Hub Operations > Exceptions (Raise Exception).'}',
            ),
            actions: [
              FilledButton(
                onPressed: () {
                  Navigator.pop(context);
                  context.go('/loading-sheets');
                },
                child: const Text('Open manifests'),
              ),
            ],
          ),
        );
      } else {
        showSubmitFailure(context, e, title: 'Manifest not created');
        // Something changed on the server (e.g. another user loaded a shipment): refresh the list.
        await _loadStock();
      }
    }
  }

  /// Out scans the scanned labels of partly scanned shipments on the new manifest. Returns the
  /// ids of shipments whose labels the server recorded (a shipment with no label scanned counts:
  /// there was nothing to record); adds a note for each one it did not.
  Future<Set<String>> _outScanLabels(
    String manifestId,
    List<PackageTally> partial,
    Map<String, ShipmentSummary> byAwb,
    List<String> notes,
  ) async {
    final recorded = <String>{};
    final labels = <(String, String)>[]; // (shipment id, label)
    for (final t in partial) {
      final id = byAwb[t.trackingNumber]?.id;
      if (id == null) continue;
      if (t.scanned.isEmpty) recorded.add(id);
      for (final n in t.scanned.toList()..sort()) {
        labels.add((id, t.packageId(n)));
      }
    }
    if (labels.isEmpty) return recorded;
    final refused = <String, String>{}; // shipment id -> reason
    try {
      final outcomes = await ref
          .read(thcRepositoryProvider)
          .outScan(manifestId: manifestId, hubBranchId: _branchId, awbs: [for (final l in labels) l.$2]);
      for (var i = 0; i < labels.length; i++) {
        final o = i < outcomes.length ? outcomes[i] : null;
        if (o == null) {
          refused.putIfAbsent(labels[i].$1, () => 'no answer');
        } else if (!o.success && !(o.message ?? '').startsWith('Already out-scanned')) {
          refused.putIfAbsent(labels[i].$1, () => o.message ?? 'refused');
        }
      }
    } on ApiException catch (e) {
      for (final l in labels) {
        refused.putIfAbsent(l.$1, () => e.outcomeUnknown ? 'no answer' : (e.message.isEmpty ? 'refused' : e.message));
      }
    }
    final noOf = {for (final s in byAwb.values) s.id: s.displayNo};
    for (final (id, _) in labels) {
      if (recorded.contains(id) || refused.containsKey(id)) continue;
      recorded.add(id);
    }
    for (final e in refused.entries) {
      notes.add('${noOf[e.key]}: out scan not recorded (${e.value}). Out scan it on Manifest Finalize.');
    }
    return recorded;
  }

  /// Short notes that failed after the manifest was created: offer a retry for the definite
  /// failures; an unconfirmed one is never retried blindly (it may have been saved).
  Future<void> _recoverShorts(
    Map<String, String> remarks,
    Map<String, String> awbOf,
    List<String> failed,
    List<String> unconfirmed,
  ) async {
    var pending = [...failed];
    final unknown = [...unconfirmed];
    while (pending.isNotEmpty || unknown.isNotEmpty) {
      if (!mounted) return;
      final retry = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Short note not saved'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pending.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'The manifest was created, but the short note was not saved for: ${pending.map((i) => awbOf[i]).join(', ')}. '
                    '${_shortNoteReason ?? ''}',
                  ),
                ),
              if (unknown.isNotEmpty)
                Text(
                  'Could not confirm whether the short note was saved for: ${unknown.map((i) => awbOf[i]).join(', ')}. '
                  'Check the shipment before raising it again.',
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
            if (pending.isNotEmpty)
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Retry')),
          ],
        ),
      );
      if (retry != true || !mounted) return;
      final still = <String>[];
      for (final id in pending) {
        try {
          await ref
              .read(quickScanRepositoryProvider)
              .raiseShort(shipmentId: id, branchId: _branchId, remarks: remarks[id]!);
        } on ApiException catch (err) {
          (err.outcomeUnknown ? unknown : still).add(id);
          _shortNoteReason = err.message;
        }
      }
      pending = still;
    }
  }

  String _scannedLabel(String id) {
    final t = _session.tallyOf(id);
    // Hub staff out scan by package, so a partly scanned shipment shows how far it got.
    final counts = _session.everyPiece || (!_pickup && ref.watch(quickScanAccessProvider).outScan);
    return counts && t != null && !t.complete ? 'Scanned ${t.scanned.length} of ${t.quantity}' : 'Scanned';
  }

  Widget _row(ShipmentSummary s, Map<String, Branch> branches) {
    final stop = fixedStop(s);
    const sub = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    return PickTile(
      key: ValueKey('row-${s.id}'),
      selected: _selected.contains(s.id),
      // A partner ticks by scanning; tapping a ticked row only takes it off.
      onChanged: !ref.watch(isVendorProvider)
          ? (v) => setState(() => v ? _selected.add(s.id) : _deselect(s.id))
          : _selected.contains(s.id)
          ? (_) => setState(() => _deselect(s.id))
          : null,
      title: s.displayNo,
      lines: [
        if (stop != null) Text('Next stop: ${branches[stop]?.label ?? 'another branch'}', style: sub),
        Text(
          [s.receiverName, s.receiverContact].nonNulls.where((v) => v.isNotEmpty).join(' · '),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        Text('${s.toCity ?? '–'} · ${s.packages ?? '–'} pkg · ${Fmt.kg(s.actualWeight)}', style: sub),
        if (_session.isScanned(s.id))
          Text(
            _scannedLabel(s.id),
            style: const TextStyle(fontSize: 12, color: AppColors.success, fontWeight: FontWeight.w600),
          ),
        if (_session.everyPiece ? _session.tallyOf(s.id) : null case final t? when t.quantity > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PackageLabelList(tally: t, dense: true),
          ),
      ],
    );
  }

  Widget _panel(
    Map<String, Branch> branches,
    AsyncValue<Map<String, Branch>> branchState,
    List<ShipmentSummary> picked,
  ) {
    final vehicles = ref.watch(vehiclesProvider);
    final list = _vehicles();
    final vehicle = _vehicle;
    final wrong = _pickup ? const <ShipmentSummary>[] : wrongLane(picked, _destination?.id);
    final options = destinationOptions(branches.values, _branchId);
    final star = _pickup ? '(optional)' : '*';
    return SectionCard(
      title: _pickup ? 'Driver and vehicle' : 'Vendor, driver and vehicle',
      icon: Icons.assignment_outlined,
      color: AppColors.teal,
      children: [
        // A failed refresh keeps the list already loaded; only a first load that failed shows the error.
        if (_pickup)
          Text(
            'From the customer to ${branches[_branchId]?.label ?? 'your hub'} (your hub)',
            style: const TextStyle(fontWeight: FontWeight.w700),
          )
        else if (branchState.hasError && !branchState.hasValue)
          ErrorView(error: branchState.error!, onRetry: () => ref.invalidate(branchDirectoryProvider))
        else
          DestinationField(
            options: options,
            selected: _destination,
            onChanged: (b) => setState(() => _destination = b),
            errorText: _tried && _destination == null ? 'Choose a hub, branch or vendor.' : null,
            reload: () => reloadDestinations(ref, _branchId),
          ),
        if (wrong.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _wrongLaneText(wrong),
              style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('driver-name'),
          controller: _driverName,
          maxLength: 120,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => _tried ? setState(() {}) : null,
          decoration: InputDecoration(
            labelText: 'Driver name $star',
            hintText: 'Enter driver name',
            counterText: '',
            errorText: _driverNameError,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('driver-mobile'),
          controller: _driverMobile,
          keyboardType: TextInputType.phone,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9+\- ]')),
            LengthLimitingTextInputFormatter(20),
          ],
          onChanged: (_) => _tried ? setState(() {}) : null,
          decoration: InputDecoration(
            labelText: 'Driver contact no. $star',
            hintText: 'e.g. 9876543210',
            errorText: _driverMobileError,
          ),
        ),
        const SizedBox(height: 12),
        if (vehicles.hasError && list.isEmpty)
          ErrorView(error: vehicles.error!, onRetry: () => ref.invalidate(vehiclesProvider))
        else
          DropdownButtonFormField<String>(
            key: ValueKey('vehicle-${list.length}-$_vehicleId'),
            initialValue: list.any((v) => v.id == _vehicleId) ? _vehicleId : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Vehicle $star',
              hintText: vehicles.isLoading ? 'Loading vehicles…' : 'Select vehicle',
              errorText: _tried && !_pickup && vehicle == null ? 'Choose a vehicle.' : null,
            ),
            items: [
              if (_pickup) const DropdownMenuItem(child: Text('No vehicle')),
              for (final v in list)
                DropdownMenuItem(
                  value: v.id,
                  child: Text(v.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _setVehicle,
          ),
        if (vehicle?.hired ?? false) ...[const SizedBox(height: 12), HireChargeField(controller: _hireCharge)],
        HiredVehicleForm(
          onAdded: (v) {
            _addedVehicles.add(v);
            _setVehicle(v.id);
          },
        ),
      ],
    );
  }

  Widget _money(String key, String label) => TextField(
    key: ValueKey('trip-$key'),
    controller: _trip[key],
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [moneyFormatter],
    decoration: InputDecoration(labelText: label, prefixText: '₹ '),
  );

  /// Folded away: most trucks go with no expenses typed and leave now. Open at a hub, where
  /// this screen is the only place to type them (no Finalize step).
  Widget _tripDetails({bool open = false}) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: ValueKey('trip-details-$open'),
      initiallyExpanded: open,
      leading: const Icon(Icons.payments_outlined, color: AppColors.orange),
      title: const Text('Trip details (optional)', style: TextStyle(fontWeight: FontWeight.w700)),
      subtitle: const Text('Departure time and trip expenses', style: TextStyle(fontSize: 12)),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.schedule, color: AppColors.primary),
          title: const Text('Departure'),
          subtitle: Text(_departure == null ? 'When dispatched' : Fmt.dateTime(_departure)),
          trailing: const Icon(Icons.edit_calendar_outlined),
          onTap: _pickDeparture,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _money('fuel', 'Fuel')),
            const SizedBox(width: 12),
            Expanded(child: _money('advance', 'Driver advance')),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _money('toll', 'Toll')),
            const SizedBox(width: 12),
            Expanded(child: _money('other', 'Other')),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    // A pickup manifest is dispatched by the server as it is created: no trip, no second step.
    final canDispatch = !_pickup && (ref.watch(sessionProvider)?.can(Permissions.manifestDispatch) ?? false);
    final partner = ref.watch(isVendorProvider);
    final hubSendOut = !_pickup && !partner && ref.watch(atHubProvider);
    // A partner always scans every package; the switch is not shown to them.
    if (partner || hubSendOut) _session.everyPiece = true;
    final branchState = ref.watch(branchNamesProvider);
    final branches = branchState.value ?? const <String, Branch>{};
    final picked = _picked;
    final visible = _visible;
    final packages = picked.fold<int>(0, (s, x) => s + (x.packages ?? 0));
    final weight = picked.any((x) => x.actualWeight == null)
        ? null
        : picked.fold<num>(0, (s, x) => s + x.actualWeight!);
    final wrong = _pickup ? const <ShipmentSummary>[] : wrongLane(picked, _destination?.id);
    final allVisibleTicked = visible.isNotEmpty && visible.every((s) => _selected.contains(s.id));
    final waiting = _filter.trim().isEmpty ? '${_stock.length} waiting' : '${visible.length} of ${_stock.length} match';

    return Scaffold(
      appBar: AppBar(
        title: Text(manifestCreateLabel(ref.watch(sessionProvider))),
        actions: [
          IconButton(tooltip: 'Refresh', onPressed: _loading ? null : _loadStock, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: ResponsiveBody(
        child: Column(
          children: [
            if (_cameraOn)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Column(
                  children: [
                    SizedBox(
                      height: (MediaQuery.sizeOf(context).height * 0.18).clamp(110.0, 170.0),
                      child: KeyedSubtree(
                        key: ValueKey(_cameraRun),
                        child: ref.watch(inlineScannerProvider)(
                          onCode: _cameraCode,
                          onClose: () => setState(() => _cameraOn = false),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ScanResultBar(last: _lastScan, trailing: '${_selected.length} picked'),
                  ],
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (ref.watch(atHubProvider) && !partner) ...[
                    SegmentedButton<bool>(
                      key: const ValueKey('manifest-kind'),
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: false, label: Text('Send out')),
                        ButtonSegment(value: true, label: Text('Pickup to my hub')),
                      ],
                      selected: {_pickup},
                      onSelectionChanged: (s) => _setPickup(s.first),
                    ),
                    const SizedBox(height: 12),
                  ],
                  // Vendor/destination, driver and vehicle first, then the shipments.
                  _panel(branches, branchState, picked),
                  if (canDispatch) ...[const SizedBox(height: 12), _tripDetails(open: hubSendOut)],
                  const SizedBox(height: 16),
                  SectionTitle('Scan shipments', icon: Icons.qr_code_scanner, color: AppColors.indigo),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('scan-field'),
                          controller: _scan,
                          focusNode: _scanFocus,
                          textInputAction: TextInputAction.done,
                          onChanged: (v) => setState(() => _filter = v),
                          onSubmitted: (_) {
                            _scanFocus.requestFocus();
                            _add();
                          },
                          decoration: scanDecoration('Shipment no.', onScan: _loading ? null : _openCamera),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(72, 52)),
                        onPressed: _loading ? null : _add,
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                  if (ref.watch(quickScanAccessProvider).outScan && !partner && !_pickup && !hubSendOut)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Scan every piece'),
                      subtitle: const Text('Out scan a shipment only when all its packages are scanned.'),
                      value: _session.everyPiece,
                      onChanged: _setEveryPiece,
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SectionTitle(waiting, icon: Icons.inventory_2_outlined, color: AppColors.purple),
                      ),
                      if (visible.isNotEmpty && !partner)
                        TextButton(
                          onPressed: () => setState(() {
                            if (allVisibleTicked) {
                              for (final s in visible) {
                                _deselect(s.id);
                              }
                            } else {
                              _selected.addAll(visible.map((s) => s.id));
                            }
                          }),
                          child: Text(allVisibleTicked ? 'Clear all' : 'Select all'),
                        ),
                    ],
                  ),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null)
                    ErrorView(error: _error!, onRetry: _loadStock)
                  else if (_stock.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        _pickup
                            ? 'No parcel waiting at a customer. Book one with Booked at: Customer.'
                            : 'Nothing waiting. Every shipment here is already on a manifest or DRS.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No waiting shipment matches "${_filter.trim()}". Press Add to check its status.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    for (final s in visible) _row(s, branches),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Container(
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TotalChip(label: 'Shipments', value: '${picked.length}', color: AppColors.indigo),
                        TotalChip(label: 'Packages', value: '$packages', color: AppColors.purple),
                        TotalChip(label: 'Weight', value: weight == null ? '—' : Fmt.kg(weight), color: AppColors.teal),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (canDispatch) ...[
                      FilledButton.icon(
                        key: const ValueKey('create-dispatch'),
                        onPressed: picked.isEmpty || _submitting || wrong.isNotEmpty
                            ? null
                            : () => _create(dispatch: true),
                        icon: _submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.onAccent),
                              )
                            : const Icon(Icons.local_shipping_outlined),
                        label: Text(
                          _submitting
                              ? 'Working…'
                              : picked.isEmpty
                              ? 'Select shipments first'
                              : '${hubSendOut ? 'Create & Dispatch' : 'Create and dispatch'} (${picked.length})',
                        ),
                      ),
                      // A hub has one step only: no manifest left to finalize later.
                      if (!hubSendOut)
                        TextButton(
                          key: const ValueKey('create-manifest'),
                          onPressed: picked.isEmpty || _submitting || wrong.isNotEmpty ? null : _create,
                          child: const Text('Save only, dispatch later'),
                        ),
                    ] else
                      FilledButton.icon(
                        key: const ValueKey('create-manifest'),
                        onPressed: picked.isEmpty || _submitting || wrong.isNotEmpty
                            ? null
                            : (_pickup ? _createPickup : _create),
                        icon: _submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.onAccent),
                              )
                            : const Icon(Icons.playlist_add_check),
                        label: Text(
                          _submitting
                              ? 'Creating…'
                              : picked.isEmpty
                              ? 'Select shipments first'
                              : '${_pickup ? 'Create pickup' : 'Create'} manifest (${picked.length})',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
