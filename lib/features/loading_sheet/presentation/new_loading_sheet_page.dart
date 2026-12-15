import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/result_animation.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/status_badge.dart';
import '../../auth/application/auth_controller.dart';
import '../../../core/storage/secure_store.dart';
import '../../quick_scan/data/quick_scan_repository.dart';
import '../../masters/data/masters.dart';
import '../../shipments/data/shipment_models.dart';
import '../../shipments/data/shipment_repository.dart';
import '../data/loading_sheet_repository.dart';
import '../data/manifest_scan_session.dart';
import '../../quick_scan/data/short_note.dart';
import '../../quick_scan/presentation/short_note_dialog.dart';
import 'manifest_scan_widgets.dart';
import '../../../core/scan_code.dart';
import '../../../core/widgets/ui.dart';

class NewLoadingSheetPage extends ConsumerStatefulWidget {
  const NewLoadingSheetPage({super.key});

  @override
  ConsumerState<NewLoadingSheetPage> createState() => _NewLoadingSheetPageState();
}

class _NewLoadingSheetPageState extends ConsumerState<NewLoadingSheetPage> {
  LoadingMode _mode = LoadingMode.hub;
  String? _destinationId;
  final _selected = <String>{};
  final _scan = TextEditingController();
  final _remarks = TextEditingController();

  /// What was physically scanned here; only these shipments are out-scanned on create.
  ManifestScanSession _session = ManifestScanSession();

  List<ShipmentSummary> _eligible = const [];

  /// All loadable shipments at this branch (next-stop mode only), to offer destinations.
  List<ShipmentSummary> _routed = const [];
  bool _loading = false;
  Object? _error;
  bool _submitting = false;
  int _generation = 0;

  String get _branchId => ref.read(sessionProvider)!.operatingBranchId!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _applyDefaultHub());
    _loadEveryPiece();
  }

  Future<void> _loadEveryPiece() async {
    final v = await ref.read(secureStoreProvider).readValue(everyPieceKey).catchError((_) => null);
    // The switch is hidden without HUB_OUT_SCAN, so a remembered 'on' must not apply there.
    if (mounted && v == '1' && ref.read(quickScanAccessProvider).outScan) setState(() => _session.everyPiece = true);
  }

  Future<void> _setEveryPiece(bool v) async {
    setState(() => _session.everyPiece = v);
    await ref.read(secureStoreProvider).writeValue(everyPieceKey, v ? '1' : '0').catchError((_) {});
  }

  /// A new selection (mode or destination changed): nothing scanned before counts any more.
  void _resetSession() => _session = ManifestScanSession()..everyPiece = _session.everyPiece;

  void _deselect(String id) {
    _selected.remove(id);
    _session.forget(id);
  }

  @override
  void dispose() {
    _scan.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _applyDefaultHub() async {
    final branches = await ref.read(branchNamesProvider.future).catchError((_) => <String, Branch>{});
    final hubId = branches[_branchId]?.assignedHubId;
    if (!mounted) return;
    if (_mode == LoadingMode.hub && _destinationId == null && hubId != null && branches[hubId]?.isHub == true) {
      await _setDestination(hubId);
    }
  }

  Future<void> _setMode(LoadingMode mode) async {
    setState(() {
      _mode = mode;
      _destinationId = null;
      _selected.clear();
      _resetSession();
      _eligible = const [];
      _routed = const [];
      _error = null;
    });
    if (mode == LoadingMode.hub) await _applyDefaultHub();
    if (mode == LoadingMode.nextStop) await _loadRouted();
  }

  Future<void> _loadRouted() async {
    final generation = ++_generation;
    setState(() => _loading = true);
    try {
      final all = await ref
          .read(loadingSheetRepositoryProvider)
          .eligible(branchId: _branchId, mode: LoadingMode.nextStop);
      if (mounted && generation == _generation) setState(() => _routed = all);
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _setDestination(String? id) async {
    final generation = ++_generation;
    setState(() {
      _destinationId = id;
      _selected.clear();
      _resetSession();
      _eligible = const [];
      _error = null;
      _loading = id != null;
    });
    if (id == null) return;
    try {
      final list = await ref
          .read(loadingSheetRepositoryProvider)
          .eligible(branchId: _branchId, mode: _mode, nextLocationId: _mode == LoadingMode.nextStop ? id : null);
      if (mounted && generation == _generation) setState(() => _eligible = list);
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  /// Scanned or typed shipment no.: select it if eligible, otherwise say why not.
  Future<void> _addByAwb(String raw) async {
    final awb = raw.trim();
    if (awb.isEmpty) return;
    _scan.clear();
    final local = _eligible
        .where((s) => matchesScan(trackingNumber: s.trackingNumber, shipmentNumber: s.shipmentNumber, raw: awb))
        .firstOrNull;
    if (local != null) {
      if (_selected.contains(local.id)) {
        showSuccess(context, '${local.displayNo} is already selected.');
      } else {
        setState(() => _selected.add(local.id));
        showSuccess(context, '${local.displayNo} added.');
      }
      return;
    }
    try {
      final detail = await ref.read(shipmentRepositoryProvider).byAwb(awb);
      if (!mounted) return;
      final s = ShipmentSummary.fromJson(detail.raw);
      final reason =
          loadingIneligibility(s, branchId: _branchId, mode: _mode, destinationId: _destinationId) ??
          'Not in the eligible list for this destination.';
      showFailure(context, ApiException(ApiErrorKind.validation, '$awb cannot be loaded: $reason'));
    } on ApiException catch (e) {
      if (!mounted) return;
      showFailure(
        context,
        e.kind == ApiErrorKind.notFound ? ApiException(ApiErrorKind.notFound, 'No shipment found for $awb.') : e,
      );
    }
  }

  /// Camera stays open; each label ticks its shipment and records it as scanned.
  Future<void> _scanAwb() => ref.read(manifestScannerProvider)(
    context,
    title: 'Scan shipments',
    onCode: (code) {
      final feedback = _session.onCode(code, _eligible);
      final id = _session.lastAddedId;
      if (id != null && mounted) setState(() => _selected.add(id));
      return feedback;
    },
  );

  Future<void> _create() async {
    final dest = _destinationId;
    if (dest == null || _selected.isEmpty || _submitting) return;
    final branches = ref.read(branchNamesProvider).value ?? const {};
    final picked = _eligible.where((s) => _selected.contains(s.id)).toList();
    final ok = await confirmAction(
      context,
      title: 'Create manifest?',
      message:
          '${picked.length} shipments to ${branches[dest]?.label ?? 'the selected branch'}.\n'
          'They will be reserved for this sheet.',
      confirmLabel: 'Create',
    );
    if (!ok || !mounted) return;

    // Out scan only what was scanned here, and only for staff allowed to out scan.
    final access = ref.read(quickScanAccessProvider);
    var outIds = access.outScan ? _session.outScanIds(_selected) : <String>[];
    final shorts = <String, String>{}; // shipment id -> remarks for the SHORT exception
    final withoutOutScan = <String>[];
    if (access.outScan) {
      final byAwb = {for (final s in picked) s.trackingNumber: s};
      for (final t in _session.incomplete(_selected)) {
        final s = byAwb[t.trackingNumber];
        if (s == null) continue;
        if (!access.raiseException) {
          withoutOutScan.add(s.displayNo);
          continue;
        }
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
      if (shorts.isNotEmpty) {
        final all = {...outIds, ...shorts.keys};
        outIds = [
          for (final s in picked)
            if (all.contains(s.id)) s.id,
        ];
      }
    }

    setState(() => _submitting = true);
    try {
      final sheet = await ref
          .read(loadingSheetRepositoryProvider)
          .create(
            branchId: _branchId,
            destinationId: dest,
            mode: _mode,
            shipmentIds: picked.map((s) => s.id).toList(),
            remarks: _remarks.text,
            outScannedShipmentIds: outIds,
          );
      if (!mounted) return;
      showSubmitSuccess(context, '${sheet.number} is ready.', title: 'Manifest created');
      // The backend out-scans all or nothing: if it did not record the out scan, a short note
      // must not be raised for a shipment that was never out scanned.
      final notRecorded = outIds.isNotEmpty && (sheet.outScannedCount ?? -1) < outIds.length;
      final awbOf = {for (final s in picked) s.id: s.displayNo};
      final failed = <String>[]; // shipment ids with a definite failure
      final unconfirmed = <String>[]; // shipment ids whose outcome is unknown
      if (!notRecorded) {
        for (final e in shorts.entries) {
          try {
            await ref
                .read(quickScanRepositoryProvider)
                .raiseShort(shipmentId: e.key, branchId: _branchId, remarks: e.value);
          } on ApiException catch (err) {
            (err.outcomeUnknown ? unconfirmed : failed).add(e.key);
          }
        }
      }
      if (!mounted) return;
      final notes = [
        if (notRecorded) 'The out scan was not recorded. Out scan these shipments in Quick Scan.',
        if (notRecorded && shorts.isNotEmpty)
          'Short shipments (${shorts.keys.map((k) => awbOf[k]).join(', ')}) must be out scanned in Quick Scan, '
              'where the short note is recorded.',
        for (final no in withoutOutScan) 'Not all pieces scanned: $no goes on the manifest without out scan.',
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
      context.pushReplacement('/loading-sheets/${sheet.id}');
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
        await _setDestination(dest);
      }
    }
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
                    'The manifest was created, but the short note was not saved for: ${pending.map((i) => awbOf[i]).join(', ')}.',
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
        }
      }
      pending = still;
    }
  }

  String _scannedLabel(String id) {
    final t = _session.tallyOf(id);
    return _session.everyPiece && t != null && !t.complete ? 'Scanned ${t.scanned.length} of ${t.quantity}' : 'Scanned';
  }

  @override
  Widget build(BuildContext context) {
    final branches = ref.watch(branchNamesProvider);
    final map = branches.value ?? const <String, Branch>{};
    final atHub = map[ref.watch(sessionProvider)?.operatingBranchId]?.isHub ?? false;
    final picked = _eligible.where((s) => _selected.contains(s.id)).toList();
    final packages = picked.fold<int>(0, (s, x) => s + (x.packages ?? 0));
    final weight = picked.fold<num>(0, (s, x) => s + (x.chargeableWeight ?? 0));

    final options = switch (_mode) {
      LoadingMode.hub => map.values.where((b) => b.isHub && b.id != _branchId).toList(),
      LoadingMode.branch => map.values.where((b) => b.id != _branchId).toList(),
      LoadingMode.nextStop => {
        for (final s in _routed)
          if ((s.nextLocationId ?? s.deliveryBranchId) case final id? when id != _branchId)
            id: map[id] ?? Branch(id: id, code: '', name: id),
      }.values.toList(),
    }..sort((a, b) => a.label.compareTo(b.label));

    return Scaffold(
      appBar: AppBar(flexibleSpace: const AppBarGradient(), title: const Text('Manifest Create')),
      body: ResponsiveBody(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SectionCard(
                    title: 'Destination',
                    icon: Icons.place_outlined,
                    color: AppColors.teal,
                    children: [
                      SegmentedButton<LoadingMode>(
                        segments: [
                          const ButtonSegment(value: LoadingMode.hub, label: Text('To hub')),
                          const ButtonSegment(value: LoadingMode.branch, label: Text('To branch')),
                          if (atHub) const ButtonSegment(value: LoadingMode.nextStop, label: Text('Next stop')),
                        ],
                        selected: {_mode},
                        onSelectionChanged: (s) => _setMode(s.first),
                      ),
                      const SizedBox(height: 14),
                      if (branches.hasError)
                        ErrorView(error: branches.error!, onRetry: () => ref.invalidate(branchDirectoryProvider))
                      else
                        DropdownButtonFormField<String>(
                          key: ValueKey('dest-$_mode-${options.length}'),
                          initialValue: options.any((o) => o.id == _destinationId) ? _destinationId : null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: _mode == LoadingMode.hub ? 'Hub' : 'Destination branch',
                            prefixIcon: const Icon(Icons.local_shipping_outlined),
                          ),
                          items: [
                            for (final b in options)
                              DropdownMenuItem(
                                value: b.id,
                                child: Text(b.label, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: _setDestination,
                        ),
                      if (_mode == LoadingMode.nextStop && !_loading && _routed.isEmpty && _error == null)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('No shipments with a next stop are waiting here.'),
                        ),
                    ],
                  ),
                  if (_destinationId != null) ...[
                    TextField(
                      controller: _scan,
                      textInputAction: TextInputAction.done,
                      onSubmitted: _addByAwb,
                      decoration: scanDecoration(
                        'Scan or type shipment no. to add',
                        onScan: _loading ? null : _scanAwb,
                      ),
                    ),
                    if (ref.watch(quickScanAccessProvider).outScan)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Scan every piece'),
                        subtitle: const Text('Out scan a shipment only when all its packages are scanned.'),
                        value: _session.everyPiece,
                        onChanged: _setEveryPiece,
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: SectionTitle(
                            'Eligible shipments (${_eligible.length})',
                            icon: Icons.inventory_2_outlined,
                            color: AppColors.purple,
                          ),
                        ),
                        if (_eligible.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() {
                              if (_selected.length == _eligible.length) {
                                for (final id in _selected.toList()) {
                                  _deselect(id);
                                }
                              } else {
                                _selected.addAll(_eligible.map((s) => s.id));
                              }
                            }),
                            child: Text(_selected.length == _eligible.length ? 'Clear all' : 'Select all'),
                          ),
                      ],
                    ),
                  ],
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null)
                    ErrorView(
                      error: _error!,
                      onRetry: () => _mode == LoadingMode.nextStop && _destinationId == null
                          ? _loadRouted()
                          : _setDestination(_destinationId),
                    )
                  else if (_destinationId != null && _eligible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No shipments are waiting to be loaded for this destination.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    for (final s in _eligible)
                      PickTile(
                        selected: _selected.contains(s.id),
                        onChanged: (v) => setState(() => v ? _selected.add(s.id) : _deselect(s.id)),
                        title: s.displayNo,
                        badge: StatusBadge(s.status),
                        lines: [
                          RouteStrip(from: s.fromCity ?? '–', to: s.toCity ?? '–'),
                          const SizedBox(height: 4),
                          Text(
                            '${s.packages ?? 0} pkg · ${Fmt.kg(s.chargeableWeight)}',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                          if (_session.isScanned(s.id))
                            Text(
                              _scannedLabel(s.id),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.success,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                  if (_destinationId != null && _eligible.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _remarks,
                      decoration: const InputDecoration(labelText: 'Remarks (optional)'),
                    ),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Container(
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  boxShadow: [BoxShadow(color: AppColors.shadow, blurRadius: 12, offset: Offset(0, -2))],
                ),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TotalChip(label: 'Shipments', value: '${picked.length}', color: AppColors.indigo),
                        TotalChip(label: 'Packages', value: '$packages', color: AppColors.purple),
                        TotalChip(label: 'Weight', value: Fmt.kg(weight), color: AppColors.teal),
                      ],
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: picked.isEmpty || _submitting ? null : _create,
                      icon: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                            )
                          : const Icon(Icons.playlist_add_check),
                      label: Text(_submitting ? 'Creating…' : 'Create manifest'),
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
