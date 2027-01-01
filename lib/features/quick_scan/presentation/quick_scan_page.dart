import '../../../core/scan_sound.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/scanner_page.dart';
import '../../../core/widgets/result_animation.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/status_badge.dart';
import '../../../core/widgets/ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../dashboard/data/dashboard_repository.dart';
import '../../drs/data/drs_repository.dart';
import '../../loading_sheet/data/loading_sheet_repository.dart';
import '../../masters/data/masters.dart';
import '../../shipments/data/shipment_models.dart';
import '../../shipments/data/shipment_repository.dart';
import '../../thc/data/thc_repository.dart';
import '../data/package_tally.dart';
import 'package_label_list.dart';
import '../data/quick_scan_repository.dart';
import '../data/short_note.dart';
import 'short_note_dialog.dart';

enum QuickScanMode {
  inScan('In-scan', 'DISPATCHED', Icons.move_to_inbox_outlined, ResultScene.inScan),
  outScan('Out Scan', 'MANIFEST_CREATED', Icons.outbox_outlined, ResultScene.outScan);

  const QuickScanMode(this.label, this.requiredStatus, this.icon, this.scene);

  final String label;

  /// The only status the server accepts this scan from.
  final String requiredStatus;
  final IconData icon;
  final ResultScene scene;
}

/// Scan one shipment in (or out at a hub) package by package. Scanning a label opens
/// its shipment and counts that package; every package must be scanned, otherwise the
/// operator confirms a short shipment and can add a note.
class QuickScanPage extends ConsumerStatefulWidget {
  const QuickScanPage({super.key, required this.mode});

  final QuickScanMode mode;

  @override
  ConsumerState<QuickScanPage> createState() => _QuickScanPageState();
}

class _QuickScanPageState extends ConsumerState<QuickScanPage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  ShipmentDetail? _shipment;
  LoadingSheet? _sheet;
  PackageTally? _tally;
  bool _loading = false;
  bool _submitting = false;

  _Done? _done;

  /// Shown under the scan box, never as a snack bar: that would cover the submit button.
  ScanFeedback? _feedback;
  bool _cameraOn = false;

  QuickScanMode get _mode => widget.mode;
  String? get _branchId => ref.read(sessionProvider)?.operatingBranchId;

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _warn(String message) {
    ScanSound.error();
    _cameraOn
        ? setState(() => _feedback = ScanFeedback(message))
        : showFailure(context, ApiException(ApiErrorKind.validation, message));
  }

  // ---------------------------------------------------------------- scanning

  Future<void> _open(String raw) async {
    final code = raw.trim();
    _input.clear();
    if (code.isEmpty || _loading) return;
    setState(() => _loading = true);
    try {
      final s = await ref.read(shipmentRepositoryProvider).byAwb(code);
      LoadingSheet? sheet;
      if (s.s('manifestId') case final id?) {
        try {
          sheet = await ref.read(loadingSheetRepositoryProvider).byId(id);
        } on ApiException {
          // Only its number and destination are shown; scanning works without it.
        }
      }
      if (!mounted) return;
      final tally = PackageTally(
        trackingNumber: s.trackingNumber,
        shipmentNumber: s.shipmentNumber,
        quantity: s.n('numberOfPackages')?.toInt() ?? 1,
      );
      setState(() {
        _shipment = s;
        _sheet = sheet;
        _tally = tally;
      });
      if (_problem == null) {
        final r = _count(code, typed: false, sound: false);
        if (!r.ok && tally.quantity > 1) {
          setState(() => _feedback = ScanFeedback('Now scan all ${tally.quantity} package labels.', ok: true));
        }
        // Opened: the shipment code of a multi-package shipment counts as a good scan too.
        ScanSound.play(ok: r.ok || tally.quantity > 1);
      } else {
        ScanSound.error();
      }
    } on ApiException catch (e) {
      if (mounted) {
        if (e.kind == ApiErrorKind.notFound) {
          _warn('No shipment found for $code.');
        } else if (_cameraOn) {
          ScanSound.error();
          setState(() => _feedback = ScanFeedback(e.message));
        } else {
          ScanSound.error();
          showFailure(context, e);
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  ScanFeedback _count(String raw, {bool typed = true, bool sound = true}) {
    final t = _tally!;
    final ack = t.scan(raw, typed: typed);
    final feedback = switch (ack) {
      ScanAck.added => ScanFeedback(
        '${t.scanned.length} of ${t.quantity} packages scanned',
        ok: true,
        finished: t.complete,
      ),
      ScanAck.duplicate => const ScanFeedback('This package is already scanned'),
      ScanAck.wrongShipment => ScanFeedback('This label is not a package of ${t.displayNo}'),
      ScanAck.needsPackage => const ScanFeedback('That is the shipment code. Scan the label on each package.'),
      ScanAck.outOfRange => ScanFeedback('This shipment has only ${t.quantity} package(s)'),
    };
    if (sound) ScanSound.of(feedback);
    setState(() => _feedback = feedback);
    if (feedback.finished && _cameraOn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _cameraOn = false);
      });
    }
    return feedback;
  }

  void _typed(String raw) {
    if (raw.trim().isEmpty || _submitting) return;
    if (_tally == null) {
      // The box is disabled during the lookup; focus it again once it is enabled.
      _open(raw).then((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _inputFocus.requestFocus();
        });
      });
      return;
    }
    _input.clear();
    _count(raw.trim());
  }

  /// A code from the camera strip: the first opens the shipment, the rest count its packages.
  ScanFeedback _cameraCode(String code) {
    if (_loading || _submitting) return const ScanFeedback('Wait a moment…', ok: true, pending: true);
    if (_tally == null) {
      final f = ScanFeedback('Looking up shipment…', ok: true, pending: true);
      setState(() => _feedback = f);
      _open(code);
      return f;
    }
    if (_problem case final p?) {
      final f = ScanFeedback(p);
      ScanSound.of(f);
      setState(() => _feedback = f);
      return f;
    }
    return _count(code, typed: false);
  }

  Future<bool> _confirmDiscard() async {
    if (_tally == null || _tally!.scanned.isEmpty || _done != null) return true;
    return confirmAction(
      context,
      title: 'Discard scans?',
      message: '${_tally!.scanned.length} scanned package(s) have not been submitted.',
      confirmLabel: 'Discard',
    );
  }

  void _reset() => setState(() {
    _shipment = null;
    _sheet = null;
    _tally = null;
    _done = null;
    _feedback = null;
    _cameraOn = false;
    _input.clear();
  });

  /// Why this shipment cannot be scanned here; null when it can.
  String? get _problem {
    final s = _shipment!;
    if (_mode == QuickScanMode.inScan && s.awaitingPickup && s.status == 'BOOKED') {
      return 'This shipment is still at the customer. Make a Pickup to my hub manifest for it first.';
    }
    if (s.status != _mode.requiredStatus) {
      final now = statusStyle(s.status).label;
      return _mode == QuickScanMode.inScan
          ? 'Cannot in scan: this shipment is "$now". Only dispatched shipments can be received.'
          : 'Cannot out scan: this shipment is "$now". It must be on an open manifest.';
    }
    if (_mode == QuickScanMode.inScan) {
      final next = s.s('nextLocationId') ?? s.deliveryBranchId;
      if (next != null && next != _branchId) {
        final name = (ref.read(branchNamesProvider).value ?? const {})[next]?.label;
        return 'This shipment is for ${name ?? 'another branch'}, not your branch.';
      }
    } else if (_sheet != null && _sheet!.bookingBranchId != _branchId) {
      return 'Manifest ${_sheet!.number} belongs to another branch.';
    }
    return null;
  }

  // ---------------------------------------------------------------- submit

  Future<void> _submit() async {
    final t = _tally!;
    if (_submitting || t.scanned.isEmpty) return;
    String? remarks;
    if (!t.complete && _mode == QuickScanMode.inScan && _shipment!.awaitingPickup) {
      _warn('Scan every package label. A parcel from the customer is received only when all are scanned.');
      return;
    }
    if (!t.complete) {
      if (_mode == QuickScanMode.outScan && !ref.read(quickScanAccessProvider).raiseException) {
        _warn('Only ${t.scanned.length} of ${t.quantity} packages scanned. Your role cannot record a short out scan.');
        return;
      }
      final note = await showDialog<String>(
        context: context,
        builder: (_) => ShortNoteDialog(
          tally: t,
          title: _mode == QuickScanMode.inScan ? 'Short shipment received' : 'Short shipment out scan',
          confirmLabel: '${_mode.label} short',
        ),
      );
      if (note == null || !mounted) return;
      remarks = shortRemarks(t, note, verb: _mode == QuickScanMode.inScan ? 'received' : 'loaded');
    }
    setState(() => _submitting = true);
    try {
      if (_mode == QuickScanMode.inScan) {
        await _inScan(t, remarks);
      } else {
        await _outScan(t, remarks);
      }
      ref.invalidate(dashboardCountsProvider);
    } on ApiException catch (e) {
      if (mounted) showSubmitFailure(context, e, title: '${_mode.label} failed', scene: _mode.scene);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _inScan(PackageTally t, String? remarks) async {
    BulkResult? result;
    try {
      result = await ref
          .read(drsRepositoryProvider)
          .inScan(
            branchId: _branchId!,
            received: [t.trackingNumber],
            manifestNumber: _sheet?.number,
            // As on the web In Scan: the server receives the shipment only when every label is
            // here; a short one stays Dispatched, gets a shortage ticket and goes on the Short
            // Shipment Report.
            scannedPackages: [for (final n in t.scanned.toList()..sort()) t.packageId(n)],
            remarks: remarks,
          );
    } on ApiException catch (e) {
      if (!e.outcomeUnknown) rethrow;
      // The answer was lost: read the shipment back rather than guessing.
      final now = await ref.read(shipmentRepositoryProvider).byId(_shipment!.id);
      if (now.status == QuickScanMode.inScan.requiredStatus) rethrow;
    }
    final failed = result?.results.where((r) => !r.success).firstOrNull;
    if (failed != null) {
      throw ApiException(ApiErrorKind.validation, failed.message ?? 'The shipment could not be received.');
    }
    final ticket = result?.shortageTicket;
    // A server that knows package scans answered with a shortage ticket: that is the record,
    // a SHORT exception on top would be a second ticket. Without one, hub staff record it.
    final asException = ticket == null && ref.read(quickScanAccessProvider).raiseException;
    final received = result == null || result.results.any((r) => r.success);
    await _finish(remarks, asException: asException, ticket: ticket, received: received);
  }

  Future<void> _outScan(PackageTally t, String? remarks) async {
    final manifestId = _shipment!.s('manifestId');
    if (manifestId == null) {
      throw const ApiException(ApiErrorKind.validation, 'This shipment is not on a manifest.');
    }
    // The server out-scans package by package and refuses a bare AWB for a shipment
    // with more than one package, so send each label that was scanned here.
    final outcomes = await ref
        .read(thcRepositoryProvider)
        .outScan(
          manifestId: manifestId,
          hubBranchId: _branchId!,
          awbs: [for (final n in t.scanned.toList()..sort()) t.packageId(n)],
        );
    // A label already out (an earlier lost answer, or out-scanned on Manifest Create) is out.
    final refused = outcomes
        .where((o) => !o.success && !(o.message ?? '').startsWith('Already out-scanned'))
        .firstOrNull;
    if (outcomes.isEmpty || refused != null) {
      throw ApiException(ApiErrorKind.validation, refused?.message ?? 'The shipment could not be out scanned.');
    }
    await _finish(remarks, asException: true);
  }

  /// The scan is saved. A short one still needs its exception; if that fails the scan
  /// stands and only the note is offered again.
  Future<void> _finish(String? remarks, {required bool asException, String? ticket, bool received = true}) async {
    final t = _tally!;
    if (mounted) {
      setState(
        () => _done = _Done(
          scanned: t.scanned.length,
          quantity: t.quantity,
          remarks: remarks,
          ticket: ticket,
          received: received,
        ),
      );
    }
    if (remarks != null && asException) await _saveShort();
  }

  Future<void> _saveShort() async {
    final done = _done!;
    if (done.saving) return;
    setState(() => _done = done.copyWith(saving: true));
    try {
      await ref
          .read(quickScanRepositoryProvider)
          .raiseShort(shipmentId: _shipment!.id, branchId: _branchId!, remarks: done.remarks!);
      if (mounted) setState(() => _done = done.copyWith(saving: false, noteSaved: true));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(
        () => _done = done.copyWith(
          saving: false,
          noteError: e.outcomeUnknown
              ? 'Could not confirm whether the short note was saved. Check the shipment before saving it again.'
              : 'The scan is saved, but the short note is not: ${e.message}',
        ),
      );
    }
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(quickScanAccessProvider);
    final allowed = _mode == QuickScanMode.inScan ? access.inScan : access.outScan;
    ref.watch(branchNamesProvider);
    return PopScope(
      canPop: !_submitting && (_done != null || (_tally?.scanned.isEmpty ?? true)),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _submitting) return;
        if (await _confirmDiscard() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(title: Text('Quick ${_mode.label}')),
        body: ResponsiveBody(
          child: !allowed
              ? EmptyView(message: 'Your role cannot ${_mode.label.toLowerCase()} shipments.', icon: Icons.lock_outline)
              : _done != null
              ? _doneView(_done!)
              : _scanView(),
        ),
      ),
    );
  }

  Widget _scanView() {
    final s = _shipment;
    final t = _tally;
    final problem = s == null ? null : _problem;
    return Column(
      children: [
        if (_cameraOn)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              children: [
                SizedBox(
                  height: (MediaQuery.sizeOf(context).height * 0.18).clamp(110.0, 170.0),
                  child: ref.watch(inlineScannerProvider)(
                    onCode: _cameraCode,
                    onClose: () => setState(() => _cameraOn = false),
                  ),
                ),
                const SizedBox(height: 8),
                ScanResultBar(last: _feedback, trailing: t == null ? '' : '${t.scanned.length}/${t.quantity}'),
              ],
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (problem == null)
                TextField(
                  controller: _input,
                  focusNode: _inputFocus,
                  enabled: !_loading && !_submitting,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (v) {
                    _inputFocus.requestFocus();
                    _typed(v);
                  },
                  decoration: scanDecoration(
                    t == null ? 'Scan label or enter shipment no.' : 'Scan label or enter package no',
                    busy: _loading,
                    onScan: () => setState(() => _cameraOn = true),
                  ),
                ),
              if (problem == null && t != null && !_cameraOn)
                if (_feedback case final f?)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        Icon(
                          f.ok ? Icons.check_circle : Icons.error_outline,
                          size: 20,
                          color: f.ok ? AppColors.success : AppColors.danger,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            f.message,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: f.ok ? AppColors.success : AppColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: 14),
              if (s == null)
                EmptyView(
                  message: 'Scan the QR code on a package label, or type the shipment number.',
                  icon: Icons.qr_code_scanner,
                )
              else ...[
                _ShipmentCard(shipment: s, sheet: _sheet, mode: _mode),
                if (problem != null)
                  _Notice(text: problem, color: AppColors.danger, icon: Icons.block)
                else
                  _TallyCard(tally: t!, mode: _mode),
                TextButton.icon(
                  onPressed: _submitting
                      ? null
                      : () async {
                          if (await _confirmDiscard() && mounted) _reset();
                        },
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Scan a different shipment'),
                ),
              ],
            ],
          ),
        ),
        if (t != null && problem == null)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  if (!t.complete && !_cameraOn) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _submitting ? null : () => setState(() => _cameraOn = true),
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Scan next'),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: t.scanned.isEmpty || _submitting ? null : _submit,
                      icon: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.onAccent),
                            )
                          : Icon(_mode.icon),
                      label: Text(_submitting ? 'Saving…' : _mode.label),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _doneView(_Done d) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      HeroCard(
        child: Column(
          children: [
            const SizedBox(height: 18),
            ResultSceneView(_mode.scene, d.short ? ResultKind.warning : ResultKind.success),
            const SizedBox(height: 22),
            Text(
              !d.received
                  ? 'Short: not received'
                  : d.short
                  ? '${_mode.label} done, short'
                  : '${_mode.label} done',
              style: const TextStyle(color: AppColors.textPrimary, fontSize: 20, fontWeight: FontWeight.w800),
            ),
            Text(_shipment!.displayNo, style: const TextStyle(color: AppColors.textPrimary, fontSize: 16)),
            Text('${d.scanned} of ${d.quantity} packages', style: const TextStyle(color: AppColors.textSecondary)),
          ],
        ),
      ),
      if (d.remarks != null)
        SectionCard(
          title: 'Short shipment',
          icon: Icons.report_problem_outlined,
          color: AppColors.warning,
          children: [
            Text(d.remarks!),
            if (d.ticket != null) InfoRow('Shortage ticket', d.ticket),
            if (!d.received)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'It stays Dispatched and is on the Short Shipment Report. '
                  'In-scan it again once every package is here.',
                ),
              ),
            if (d.saving) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
            if (d.noteSaved)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Short exception recorded.', style: TextStyle(color: AppColors.success)),
              ),
            if (d.noteError != null) ...[
              const SizedBox(height: 8),
              Text(d.noteError!, style: const TextStyle(color: AppColors.danger)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: d.saving ? null : _saveShort,
                icon: const Icon(Icons.refresh),
                label: const Text('Save note again'),
              ),
            ],
          ],
        ),
      FilledButton.icon(
        onPressed: d.saving ? null : _reset,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('Scan next shipment'),
      ),
      const SizedBox(height: 10),
      OutlinedButton(onPressed: d.saving ? null : () => context.go('/home'), child: const Text('Done')),
    ],
  );
}

class _Done {
  const _Done({
    required this.scanned,
    required this.quantity,
    this.remarks,
    this.ticket,
    this.received = true,
    this.saving = false,
    this.noteSaved = false,
    this.noteError,
  });

  final int scanned;
  final int quantity;
  final String? remarks;
  final String? ticket;

  /// False when the server kept a short shipment Dispatched (package-level In Scan).
  final bool received;
  final bool saving;
  final bool noteSaved;
  final String? noteError;

  bool get short => scanned < quantity;

  _Done copyWith({required bool saving, bool noteSaved = false, String? noteError}) => _Done(
    scanned: scanned,
    quantity: quantity,
    remarks: remarks,
    ticket: ticket,
    received: received,
    saving: saving,
    noteSaved: noteSaved,
    noteError: noteError,
  );
}

class _ShipmentCard extends ConsumerWidget {
  const _ShipmentCard({required this.shipment, required this.sheet, required this.mode});

  final ShipmentDetail shipment;
  final LoadingSheet? sheet;
  final QuickScanMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = shipment;
    final branches = ref.watch(branchNamesProvider).value ?? const <String, Branch>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HeroCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.displayNo,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20)),
                    child: StatusBadge(s.status),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              RouteStrip(
                from: s.s('fromCity') ?? branches[s.bookingBranchId]?.label ?? '–',
                to: s.s('toCity') ?? branches[s.deliveryBranchId]?.label ?? '–',
              ),
            ],
          ),
        ),
        SectionCard(
          title: 'Shipment details',
          icon: Icons.inventory_2_outlined,
          color: AppColors.purple,
          children: [
            InfoRow('Quantity', '${s.n('numberOfPackages')?.toInt() ?? 1} packages'),
            InfoRow('Weight', Fmt.kg(s.n('chargeableWeight'))),
            InfoRow('Sender', s.s('senderName')),
            InfoRow('Receiver', [s.s('receiverName'), s.s('receiverContact')].nonNulls.join(' · ')),
            InfoRow('Delivery branch', branches[s.deliveryBranchId]?.label),
            InfoRow('Manifest No', sheet?.number),
          ],
        ),
      ],
    );
  }
}

class _TallyCard extends StatelessWidget {
  const _TallyCard({required this.tally, required this.mode});

  final PackageTally tally;
  final QuickScanMode mode;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Packages scanned',
    icon: Icons.qr_code_scanner,
    color: AppColors.indigo,
    trailing: Text(
      '${tally.scanned.length} / ${tally.quantity}',
      style: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: tally.complete ? AppColors.success : AppColors.primary,
      ),
    ),
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: tally.scanned.length / tally.quantity,
          minHeight: 8,
          backgroundColor: AppColors.field,
          color: tally.complete ? AppColors.success : AppColors.primary,
        ),
      ),
      const SizedBox(height: 12),
      PackageLabelList(tally: tally),
      const SizedBox(height: 10),
      Text(
        tally.complete
            ? 'All packages scanned.'
            : 'Scan every package label. If a label cannot be read, type its package number.',
        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
      ),
    ],
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.color, required this.icon});

  final String text;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
    child: Row(
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}
