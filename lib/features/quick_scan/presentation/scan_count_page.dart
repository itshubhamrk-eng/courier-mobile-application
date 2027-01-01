import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/scan_sound.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/scanner_page.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../shipments/data/shipment_models.dart';
import '../../shipments/data/shipment_repository.dart';
import '../data/package_tally.dart';
import '../data/scan_count.dart';

/// Counts shipments and packages by scanning their labels, for a stock check or before loading.
/// Nothing is saved: no status changes and the count is gone once the page is left.
class ScanCountPage extends ConsumerStatefulWidget {
  const ScanCountPage({super.key});

  @override
  ConsumerState<ScanCountPage> createState() => _ScanCountPageState();
}

class _ScanCountPageState extends ConsumerState<ScanCountPage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  var _count = ScanCount();
  bool _cameraOn = true;
  int _lookups = 0;
  ScanFeedback? _feedback;

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  /// A label of a known shipment counts at once; the first one of a shipment is looked up, and
  /// more labels can be scanned meanwhile.
  ScanFeedback _scan(String raw) {
    final code = raw.trim();
    final hit = _count.scan(code);
    if (hit != null) return _show(_said(hit.tally, hit.ack));
    _lookUp(code);
    return _show(const ScanFeedback('Looking up shipment…', ok: true, pending: true));
  }

  ScanFeedback _show(ScanFeedback f) {
    ScanSound.of(f);
    setState(() => _feedback = f);
    return f;
  }

  Future<void> _lookUp(String code) async {
    final count = _count;
    setState(() => _lookups++);
    ScanFeedback result;
    try {
      final s = await _find(code);
      final r = count.scanNew(
        code,
        PackageTally(
          trackingNumber: s.trackingNumber,
          shipmentNumber: s.shipmentNumber,
          quantity: s.n('numberOfPackages')?.toInt() ?? 1,
        ),
      );
      result = _said(r.tally, r.ack);
    } on ApiException catch (e) {
      result = ScanFeedback(
        e.kind == ApiErrorKind.notFound
            ? 'No shipment found for $code. Not counted.'
            : 'Not counted, scan it again: ${e.message}',
      );
    }
    if (!mounted) return;
    setState(() => _lookups--);
    // Cleared while this was looked up: it belongs to the old count.
    if (identical(count, _count)) _show(result);
  }

  /// The label prints `<shipment no.>-002`, which the server does not know; without the box
  /// number it does.
  Future<ShipmentDetail> _find(String code) async {
    final repo = ref.read(shipmentRepositoryProvider);
    try {
      return await repo.byAwb(code);
    } on ApiException catch (e) {
      final no = RegExp(r'^(.+?)[\s/-]+\d{1,3}$').firstMatch(code)?.group(1);
      if (e.kind != ApiErrorKind.notFound || no == null) rethrow;
      return repo.byAwb(no);
    }
  }

  ScanFeedback _said(PackageTally t, ScanAck ack) => switch (ack) {
    ScanAck.added => ScanFeedback('${t.displayNo}: ${t.scanned.length} of ${t.quantity} counted', ok: true),
    ScanAck.duplicate => ScanFeedback('${t.displayNo}: this box is already counted'),
    ScanAck.needsPackage => ScanFeedback('${t.displayNo} has ${t.quantity} boxes. Scan the label on each box.'),
    ScanAck.outOfRange => ScanFeedback('${t.displayNo} has only ${t.quantity} box(es). Not counted.'),
    ScanAck.wrongShipment => ScanFeedback('This label does not match ${t.displayNo}. Not counted.'),
  };

  Future<void> _clear() async {
    final yes = await confirmAction(
      context,
      title: 'Start again?',
      message: 'The count goes back to zero.',
      confirmLabel: 'Clear',
    );
    if (!yes || !mounted) return;
    setState(() {
      _count = ScanCount();
      _feedback = null;
    });
  }

  bool get _empty => _count.shipments.isEmpty && _lookups == 0;

  @override
  Widget build(BuildContext context) {
    final allowed = ref.watch(sessionProvider)?.can(Permissions.shipmentRead) ?? false;
    return PopScope(
      canPop: _empty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await confirmAction(
          context,
          title: 'Leave the count?',
          message: 'The count is not saved. Note it down first if you need it.',
          confirmLabel: 'Leave',
        );
        if (leave && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Scan & Count'),
          actions: [
            if (!_empty) IconButton(tooltip: 'Start again', icon: const Icon(Icons.restart_alt), onPressed: _clear),
          ],
        ),
        body: ResponsiveBody(
          child: allowed
              ? _body()
              : const EmptyView(message: 'Your role cannot view shipments.', icon: Icons.lock_outline),
        ),
      ),
    );
  }

  Widget _body() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(
          children: [
            if (_cameraOn) ...[
              SizedBox(
                height: (MediaQuery.sizeOf(context).height * 0.18).clamp(110.0, 170.0),
                child: ref.watch(inlineScannerProvider)(
                  onCode: _scan,
                  onClose: () => setState(() => _cameraOn = false),
                ),
              ),
              const SizedBox(height: 8),
            ],
            ScanResultBar(last: _feedback, trailing: _lookups > 0 ? '…' : ''),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _Total('Shipments', _count.shipments.length, const Key('count-shipments'))),
                const SizedBox(width: 10),
                Expanded(child: _Total('Packages (Qty)', _count.packages, const Key('count-packages'))),
              ],
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _input,
              focusNode: _inputFocus,
              textInputAction: TextInputAction.done,
              onSubmitted: (v) {
                _input.clear();
                _inputFocus.requestFocus();
                if (v.trim().isNotEmpty) _scan(v);
              },
              decoration: scanDecoration(
                'Or type the no. on the label',
                onScan: () => setState(() => _cameraOn = true),
              ),
            ),
            const SizedBox(height: 12),
            if (_count.shipments.isEmpty)
              const EmptyView(
                message: 'Scan the label on each box. Every box counts once, even if it is scanned again.',
                icon: Icons.qr_code_scanner,
              ),
            for (final t in _count.shipments)
              _CountRow(tally: t, onRemove: () => setState(() => _count.shipments.remove(t))),
          ],
        ),
      ),
    ],
  );
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.value, this.valueKey);

  final String label;
  final int value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      children: [
        Text(
          '$value',
          key: valueKey,
          style: const TextStyle(fontSize: 34, height: 1.1, fontWeight: FontWeight.w800, color: AppColors.primary),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
      ],
    ),
  );
}

class _CountRow extends StatelessWidget {
  const _CountRow({required this.tally, required this.onRemove});

  final PackageTally tally;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = tally;
    final color = t.complete ? AppColors.success : AppColors.warning;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
        child: Row(
          children: [
            Icon(t.complete ? Icons.check_circle : Icons.pending_outlined, color: color, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.displayNo, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  if (!t.complete)
                    Text(
                      'Not scanned: ${t.missing.join(', ')}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
            Text(
              '${t.scanned.length} / ${t.quantity}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            IconButton(
              tooltip: 'Remove ${t.displayNo}',
              icon: const Icon(Icons.close, size: 20, color: AppColors.textSecondary),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}
