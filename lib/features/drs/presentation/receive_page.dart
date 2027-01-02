import '../../../core/scan_sound.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/scanner_page.dart';
import '../../../core/widgets/result_animation.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/application/auth_controller.dart';
import '../../loading_sheet/data/loading_sheet_repository.dart';
import '../../loading_sheet/presentation/loading_sheet_detail_page.dart';
import '../../masters/data/masters.dart';
import '../data/drs_repository.dart';
import '../data/receive_tally.dart';
import '../../quick_scan/data/quick_scan_repository.dart';
import '../../shipments/data/shipment_models.dart';
import '../../../core/widgets/ui.dart';

/// Receive an incoming THC by scanning every package label, as the web In Scan does. A shipment
/// is received only when all its packages are scanned; short ones stay Dispatched and the server
/// puts them on the Short Shipment Report with a shortage ticket.
class ReceivePage extends ConsumerStatefulWidget {
  const ReceivePage({super.key, required this.manifestId});

  final String manifestId;

  @override
  ConsumerState<ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends ConsumerState<ReceivePage> {
  ManifestReceiveTally? _tally;
  final _scan = TextEditingController();
  final _remarks = TextEditingController();
  final _manualFocus = FocusNode();
  bool _submitting = false;
  bool _cameraOn = false;
  ScanFeedback? _lastScan;
  BulkResult? _result;

  /// What was sent when an answer got lost. The server raises a new shortage ticket each time short
  /// shipments are sent, so the next try looks first.
  ///
  /// [complete]: the fully scanned shipments (by tracking number); only these change once received.
  /// [unverifiable]: a lost receipt held none of them, so nothing shows whether it was saved. Once
  /// that has happened, no later receipt makes it checkable.
  ({Set<String> complete, bool short, bool unverifiable})? _lost;

  /// True when [_result] was read back from the shipments, so a shortage ticket has no number here.
  bool _ticketUnknown = false;

  @override
  void dispose() {
    _scan.dispose();
    _remarks.dispose();
    _manualFocus.dispose();
    super.dispose();
  }

  /// Marks one scanned or typed code as received and says what happened.
  ScanFeedback _receive(String raw, SheetWithShipments data) {
    final f = _check(raw, data);
    ScanSound.of(f);
    return f;
  }

  ManifestReceiveTally _of(SheetWithShipments data) =>
      _tally ??= ManifestReceiveTally(manifestNumber: data.sheet.number, shipments: data.shipments);

  ScanFeedback _check(String raw, SheetWithShipments data) {
    // What is being sent must not change under it.
    if (_submitting) return const ScanFeedback('Wait, the receipt is being sent');
    final f = _of(data).scan(raw);
    if (f.ok) setState(() {});
    return f;
  }

  void _mark(String raw, SheetWithShipments data) {
    _scan.clear();
    if (raw.trim().isEmpty) return;
    final f = _receive(raw, data);
    if (f.ok) {
      showSuccess(context, f.message);
    } else {
      showFailure(context, ApiException(ApiErrorKind.validation, '${f.message}.'));
    }
  }

  /// From the camera in the top third of the page; it closes once every shipment is in.
  ScanFeedback _cameraScan(String code, SheetWithShipments data) {
    final f = _receive(code, data);
    setState(() => _lastScan = f);
    if (f.finished) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _cameraOn = false);
        showSuccess(context, 'All ${data.shipments.length} scanned. Camera closed.');
      });
    }
    return f;
  }

  /// Shows the result when the lost receipt turns out to be saved. A received shipment is no longer
  /// Dispatched, or no longer on this manifest (a parcel from the customer leaves it).
  Future<bool> _showIfSaved(SheetWithShipments data) async {
    final lost = _lost;
    if (lost == null || lost.complete.isEmpty) return false;
    final now = {
      for (final s in await ref.read(loadingSheetRepositoryProvider).shipmentsOf(data.sheet.id))
        s.trackingNumber: s.status,
    };
    final waiting = lost.complete.where((t) => now[t] == 'DISPATCHED').toList();
    final received = lost.complete.length - waiting.length;
    if (received == 0) return false;
    if (mounted) {
      setState(() {
        _ticketUnknown = lost.short;
        _result = BulkResult(
          results: [
            for (final t in waiting)
              MovementOutcome(
                reference: t,
                success: false,
                message: 'Not received. Open the manifest and scan it again.',
              ),
          ],
          successCount: received,
          failureCount: waiting.length,
        );
      });
    }
    return true;
  }

  Future<void> _confirm(SheetWithShipments data) async {
    final t = _of(data);
    if (!t.anyScanned || _submitting) return;
    final short = t.short;
    final ok = await confirmAction(
      context,
      title: 'Confirm receipt?',
      message: [
        '${t.complete.length} of ${data.shipments.length} shipments fully scanned '
            '(${t.packagesScanned} of ${t.packagesTotal} packages).',
        if (short.isNotEmpty)
          short.length == 1
              ? '1 short: it stays Dispatched, goes on the Short Shipment Report and a shortage ticket is raised.'
              : '${short.length} short: they stay Dispatched, go on the Short Shipment Report and a shortage '
                    'ticket is raised.',
      ].join('\n\n'),
      confirmLabel: 'Confirm',
    );
    if (!ok || !mounted) return;
    setState(() => _submitting = true);
    // What this request holds, fixed before it goes; null while nothing was sent.
    ({Set<String> complete, bool short})? sent;
    try {
      if (await _showIfSaved(data) || !mounted) return;
      if (_lost?.unverifiable ?? false) {
        final again = await confirmAction(
          context,
          title: 'Send again?',
          message:
              'The last answer was lost and the app cannot check whether it was saved. The short shipments may '
              'already have a shortage ticket, and sending again may raise a second one. Check the shortage '
              'tickets on the web first.',
          confirmLabel: 'Send again',
        );
        if (!again || !mounted) return;
      }
      sent = (
        complete: {
          for (final s in t.complete)
            if (s.status == 'DISPATCHED') s.trackingNumber,
        },
        short: t.short.isNotEmpty,
      );
      final result = await ref
          .read(drsRepositoryProvider)
          .inScan(
            branchId: ref.read(sessionProvider)!.operatingBranchId!,
            // Every shipment on the manifest with the labels scanned: the server receives the
            // fully scanned ones and reports the rest as short.
            received: [for (final s in data.shipments) s.trackingNumber],
            manifestNumber: data.sheet.number,
            scannedPackages: t.scannedPackages,
            remarks: _remarks.text,
          );
      if (mounted) setState(() => _result = result);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (!e.outcomeUnknown || (sent == null && _lost == null)) {
        showSubmitFailure(context, e, title: 'Receipt not saved', scene: ResultScene.inScan);
        return;
      }
      if (sent case final request?) {
        _lost = (
          complete: {...?_lost?.complete, ...request.complete},
          short: request.short || (_lost?.short ?? false),
          unverifiable: (_lost?.unverifiable ?? false) || (request.short && request.complete.isEmpty),
        );
        try {
          if (await _showIfSaved(data)) return;
        } on ApiException {
          // No signal yet: the next Confirm looks again.
        }
        if (!mounted) return;
      }
      showSubmitFailure(
        context,
        ApiException(
          ApiErrorKind.network,
          _lost!.unverifiable
              ? 'The connection dropped. The receipt and its shortage ticket may already be saved, and the app cannot '
                    'check it. Check the shortage tickets on the web before you confirm again.'
              : 'The connection dropped. The receipt may already be saved. When you have signal, press Confirm receipt '
                    'again: the app checks before it sends anything.',
        ),
        title: 'Receipt not confirmed',
        scene: ResultScene.inScan,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _clearScans(ManifestReceiveTally t) async {
    final ok = await confirmAction(
      context,
      title: 'Clear scans?',
      message: 'All ${t.packagesScanned} scanned package(s) will be cleared.',
      confirmLabel: 'Clear',
    );
    if (ok && mounted) {
      setState(() {
        t.clear();
        _lastScan = null;
      });
    }
  }

  Widget _packagesBadge(ManifestReceiveTally t, ShipmentSummary s) {
    final tally = t.tallyOf(s);
    final color = tally.complete
        ? AppColors.teal
        : tally.scanned.isEmpty
        ? AppColors.textSecondary
        : AppColors.danger;
    return Text(
      '${tally.scanned.length}/${tally.quantity} pkg',
      style: TextStyle(color: color, fontWeight: FontWeight.w700),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(loadingSheetDetailProvider(widget.manifestId));
    final branches = ref.watch(branchNamesProvider).value ?? const <String, Branch>{};
    return Scaffold(
      appBar: AppBar(title: Text(data.value?.sheet.number ?? 'Receive')),
      body: ResponsiveBody(
        child: switch (data) {
          AsyncData(:final value) when _result != null => _ResultView(
            result: _result!,
            shipments: value.shipments,
            ticketUnknown: _ticketUnknown,
          ),
          AsyncData(:final value) => _body(value, branches),
          AsyncError(:final error) => ErrorView(
            error: error,
            onRetry: () => ref.invalidate(loadingSheetDetailProvider(widget.manifestId)),
          ),
          _ => const LoadingView(),
        },
      ),
    );
  }

  Widget _body(SheetWithShipments value, Map<String, Branch> branches) {
    final t = _of(value);
    final done = t.complete.length;
    final total = value.shipments.length;
    // The server lets only these receive; others may look but not confirm.
    final canReceive = ref.watch(quickScanAccessProvider).inScan;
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
                    onCode: (code) => _cameraScan(code, value),
                    onClose: () => setState(() => _cameraOn = false),
                  ),
                ),
                const SizedBox(height: 8),
                ScanResultBar(last: _lastScan, trailing: '$done/$total'),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('manual-entry'),
                  controller: _scan,
                  focusNode: _manualFocus,
                  textInputAction: TextInputAction.done,
                  textCapitalization: TextCapitalization.characters,
                  onSubmitted: (v) {
                    _scan.clear();
                    _manualFocus.requestFocus();
                    if (v.trim().isEmpty) return;
                    _cameraScan(v, value);
                  },
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.keyboard_outlined),
                    hintText: "Can't scan? Type shipment no.-package no. (e.g. B1-2)",
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!_cameraOn) ...[
                HeroCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'INCOMING FROM',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 12, letterSpacing: 1),
                      ),
                      Text(
                        value.sheet.fromLabel(branches) ?? '–',
                        style: const TextStyle(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            '$done / $total',
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text('received', style: TextStyle(color: AppColors.textSecondary)),
                        ],
                      ),
                      Text(
                        '${t.packagesScanned} of ${t.packagesTotal} packages scanned',
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: t.packagesTotal == 0 ? 0 : t.packagesScanned / t.packagesTotal,
                          minHeight: 8,
                          backgroundColor: AppColors.field,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextField(
                  controller: _scan,
                  onSubmitted: (v) => _mark(v, value),
                  decoration: scanDecoration(
                    'Scan every package label',
                    onScan: () => setState(() {
                      _cameraOn = true;
                      _lastScan = null;
                    }),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SectionTitle(
                      '$done of $total received',
                      icon: Icons.move_to_inbox_outlined,
                      color: AppColors.teal,
                    ),
                  ),
                  if (t.anyScanned)
                    TextButton(onPressed: _submitting ? null : () => _clearScans(t), child: const Text('Clear scans')),
                ],
              ),
              for (final s in value.shipments)
                // Ticked by scanning its labels only, never by tapping.
                PickTile(
                  selected: t.tallyOf(s).complete,
                  onChanged: null,
                  title: s.displayNo,
                  color: AppColors.teal,
                  badge: _packagesBadge(t, s),
                  lines: [
                    Text(
                      [s.receiverName, s.toCity].nonNulls.join(' · '),
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              TextField(
                controller: _remarks,
                decoration: const InputDecoration(labelText: 'Remarks (optional)'),
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: !canReceive
                ? const Text(
                    'Your role cannot receive manifests. Ask an admin for Manifest Receive or Hub In Scan.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.danger),
                  )
                : FilledButton.icon(
                    onPressed: !t.anyScanned || _submitting ? null : () => _confirm(value),
                    icon: _submitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.onAccent),
                          )
                        : const Icon(Icons.inventory_outlined),
                    label: Text(
                      _submitting
                          ? 'Saving…'
                          : t.anyScanned
                          ? 'Confirm receipt'
                          : 'Scan a package to receive',
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _ResultView extends StatelessWidget {
  const _ResultView({required this.result, required this.shipments, this.ticketUnknown = false});

  final BulkResult result;
  final List<ShipmentSummary> shipments;

  /// Short shipments were sent, but the answer with the ticket number was lost.
  final bool ticketUnknown;

  /// The server names each result by its AWB; people know the shipment no.
  String _displayNo(String reference) =>
      shipments.where((s) => s.trackingNumber == reference).firstOrNull?.displayNo ?? reference;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      const SizedBox(height: 18),
      ResultSceneView(
        ResultScene.inScan,
        // Short shipments were left Dispatched: not a clean success even when nothing failed.
        result.shortageTicket != null || ticketUnknown
            ? ResultKind.warning
            : ResultKind.ofCounts(ok: result.successCount, failed: result.failureCount),
      ),
      const SizedBox(height: 26),
      Text(
        '${result.successCount} received${result.failureCount > 0 ? ', ${result.failureCount} failed' : ''}',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      if (result.shortageTicket != null || ticketUnknown)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            result.shortageTicket == null
                ? 'Short shipments stay Dispatched and are on the Short Shipment Report. Find their shortage ticket on the web.'
                : 'Shortage ticket ${result.shortageTicket} raised. Short shipments stay Dispatched and are on the Short Shipment Report.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.danger),
          ),
        ),
      const SizedBox(height: 12),
      for (final o in result.results.where((o) => !o.success))
        ListTile(
          leading: const Icon(Icons.error_outline, color: AppColors.danger),
          title: Text(_displayNo(o.reference)),
          subtitle: Text(o.message ?? 'Failed'),
        ),
      const SizedBox(height: 12),
      FilledButton(onPressed: () => context.pop(), child: const Text('Done')),
    ],
  );
}
