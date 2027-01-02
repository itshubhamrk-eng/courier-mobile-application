import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/network/api_exception.dart';
import '../../core/scan_code.dart';
import '../../core/widgets/scanner_page.dart';
import '../../core/widgets/state_views.dart';
import '../../core/widgets/ui.dart';
import '../auth/application/auth_controller.dart';
import '../shipments/data/shipment_models.dart';
import '../shipments/data/shipment_repository.dart';
import 'document_page.dart';
import 'document_service.dart';

/// Most shipments one Bulk Label Print run takes.
const bulkLabelMax = 100;

/// One shipment chosen for printing.
typedef BulkLabelItem = ({String id, String shipmentNumber, String trackingNumber, int packages, String? to});

BulkLabelItem _fromSummary(ShipmentSummary s) => (
  id: s.id,
  shipmentNumber: s.shipmentNumber,
  trackingNumber: s.trackingNumber,
  packages: (s.packages ?? 1) < 1 ? 1 : s.packages ?? 1,
  to: s.toCity,
);

BulkLabelItem _fromDetail(ShipmentDetail s) {
  final n = s.n('numberOfPackages')?.toInt() ?? 1;
  return (
    id: s.id,
    shipmentNumber: s.shipmentNumber,
    trackingNumber: s.trackingNumber,
    packages: n < 1 ? 1 : n,
    to: s.s('toCity'),
  );
}

String _no(BulkLabelItem i) => shipmentNo(i.shipmentNumber, i.trackingNumber);

/// Bookings of this branch or hub on one day, for the Select list. Cancelled ones are left out.
final _bookedOnProvider = FutureProvider.autoDispose.family<List<ShipmentSummary>, ({String branchId, DateTime day})>(
  (ref, arg) async => [
    for (final s in await ref.watch(shipmentRepositoryProvider).bookedOn(arg.branchId, arg.day))
      if (s.status != 'CANCELLED') s,
  ],
);

/// Bulk Label Print: type or scan shipment numbers, or tick them from a day's bookings, then
/// print every label of every shipment in one job.
class BulkLabelsPage extends ConsumerStatefulWidget {
  const BulkLabelsPage({super.key});

  @override
  ConsumerState<BulkLabelsPage> createState() => _BulkLabelsPageState();
}

class _BulkLabelsPageState extends ConsumerState<BulkLabelsPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _chosen = <BulkLabelItem>[];
  DateTime _day = DateUtils.dateOnly(DateTime.now());
  LabelSize _size = LabelSize.inch4x6;
  String? _message;
  bool _looking = false;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  int get _labels => _chosen.fold(0, (sum, i) => sum + i.packages);

  /// Adds [items] not yet chosen, up to [bulkLabelMax]; says so when some did not fit.
  void _addAll(Iterable<BulkLabelItem> items) {
    var cut = false;
    setState(() {
      _message = null;
      for (final i in items) {
        if (_chosen.any((c) => c.id == i.id)) continue;
        if (_chosen.length >= bulkLabelMax) {
          cut = true;
          break;
        }
        _chosen.add(i);
      }
      if (cut) _message = 'Up to $bulkLabelMax shipments per print. Print these first, then add the rest.';
    });
  }

  Future<void> _lookUp([String? scanned]) async {
    final raw = (scanned ?? _input.text).trim();
    if (raw.isEmpty || _looking) return;
    final already = _chosen
        .where((c) => matchesScan(trackingNumber: c.trackingNumber, shipmentNumber: c.shipmentNumber, raw: raw))
        .firstOrNull;
    if (already != null) {
      setState(() => _message = '${_no(already)} is already in the list.');
      return;
    }
    if (_chosen.length >= bulkLabelMax) {
      setState(() => _message = 'Up to $bulkLabelMax shipments per print. Print these first, then add the rest.');
      return;
    }
    setState(() {
      _looking = true;
      _message = null;
    });
    try {
      final item = _fromDetail(await ref.read(shipmentRepositoryProvider).byAwb(raw));
      if (!mounted) return;
      setState(() {
        if (_chosen.any((c) => c.id == item.id)) {
          _message = '${_no(item)} is already in the list.';
        } else {
          _chosen.add(item);
          _input.clear();
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(
        () => _message = e.kind == ApiErrorKind.notFound
            ? 'No shipment found for "$raw". Check the number and try again.'
            : 'Could not look up "$raw": ${e.message}',
      );
    } finally {
      if (mounted) {
        setState(() => _looking = false);
        _focus.requestFocus();
      }
    }
  }

  Future<void> _scan() async {
    final value = await ScannerPage.scan(context, title: 'Scan shipment no');
    if (value == null || !mounted) return;
    await _lookUp(value);
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(now.year - 1),
      lastDate: now,
    );
    if (day != null && mounted) setState(() => _day = DateUtils.dateOnly(day));
  }

  void _print() {
    final ids = [for (final i in _chosen) i.id];
    final size = _size;
    final count = ids.length;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DocumentPage(
          title: 'Labels · $count shipment${count == 1 ? '' : 's'} · ${size.title}',
          fileName: 'labels-$count-shipments-${size.name}.pdf',
          build: (_) => ref.read(documentServiceProvider).labelsMany(ids, size: size),
          labels: size,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final branchId = ref.watch(sessionProvider)?.operatingBranchId;
    final labels = _labels;
    return Scaffold(
      appBar: AppBar(title: const Text('Bulk Label Print')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<LabelSize>(
                key: const ValueKey('bulk-size'),
                initialValue: _size,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Label size', isDense: true),
                items: [for (final s in LabelSize.values) DropdownMenuItem(value: s, child: Text(s.title))],
                onChanged: (s) => setState(() => _size = s ?? _size),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              key: const ValueKey('bulk-print'),
              onPressed: _chosen.isEmpty ? null : _print,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              icon: const Icon(Icons.print_outlined),
              label: Text('Print labels ($labels)'),
            ),
          ],
        ),
      ),
      body: ResponsiveBody(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SectionCard(
              title: 'Enter shipment no',
              icon: Icons.keyboard_outlined,
              children: [
                TextField(
                  key: const ValueKey('bulk-no'),
                  controller: _input,
                  focusNode: _focus,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _lookUp(),
                  decoration: InputDecoration(
                    hintText: 'Shipment no, AWB or package sticker',
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Scan',
                          icon: const Icon(Icons.qr_code_scanner),
                          onPressed: _looking ? null : _scan,
                        ),
                        IconButton(
                          key: const ValueKey('bulk-add'),
                          tooltip: 'Add',
                          icon: _looking
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.add),
                          onPressed: _looking ? null : _lookUp,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_message case final m?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      m,
                      key: const ValueKey('bulk-message'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SectionCard(
              title: 'To print',
              icon: Icons.label_outline,
              children: [
                Text(
                  _chosen.isEmpty
                      ? 'No shipments yet'
                      : '${_chosen.length} shipment${_chosen.length == 1 ? '' : 's'} · '
                            '$labels label${labels == 1 ? '' : 's'}',
                  key: const ValueKey('bulk-summary'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                for (final i in _chosen)
                  ListTile(
                    key: ValueKey('bulk-chosen-${i.id}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(_no(i)),
                    subtitle: Text(
                      [if (i.to != null) 'To ${i.to}', '${i.packages} label${i.packages == 1 ? '' : 's'}'].join(' · '),
                    ),
                    trailing: IconButton(
                      key: ValueKey('bulk-remove-${i.id}'),
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        _chosen.removeWhere((c) => c.id == i.id);
                        _message = null;
                      }),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (branchId != null) _select(branchId),
          ],
        ),
      ),
    );
  }

  Widget _select(String branchId) {
    final list = ref.watch(_bookedOnProvider((branchId: branchId, day: _day)));
    final today = DateUtils.isSameDay(_day, DateTime.now());
    return SectionCard(
      title: 'Select from bookings',
      icon: Icons.checklist,
      trailing: TextButton.icon(
        key: const ValueKey('bulk-date'),
        onPressed: _pickDay,
        icon: const Icon(Icons.event, size: 18),
        label: Text(today ? 'Today' : Fmt.date(_day)),
      ),
      children: [
        switch (list) {
          AsyncData(:final value) when value.isEmpty => Text(
            'No bookings ${today ? 'today' : 'on ${Fmt.date(_day)}'}.',
          ),
          AsyncData(:final value) => _rows(value),
          AsyncError(:final error) => ErrorView(
            error: error,
            onRetry: () async => ref.invalidate(_bookedOnProvider((branchId: branchId, day: _day))),
          ),
          _ => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
        },
      ],
    );
  }

  Widget _rows(List<ShipmentSummary> rows) {
    final chosen = {for (final c in _chosen) c.id};
    final picked = rows.where((r) => chosen.contains(r.id)).length;
    return Column(
      children: [
        CheckboxListTile(
          key: const ValueKey('bulk-select-all'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          tristate: true,
          value: picked == 0 ? false : (picked == rows.length ? true : null),
          title: Text('Select all (${rows.length})'),
          onChanged: (_) {
            if (picked == rows.length) {
              setState(() {
                _chosen.removeWhere((c) => rows.any((r) => r.id == c.id));
                _message = null;
              });
            } else {
              _addAll(rows.map(_fromSummary));
            }
          },
        ),
        for (final r in rows)
          CheckboxListTile(
            key: ValueKey('bulk-pick-${r.id}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            value: chosen.contains(r.id),
            title: Text(r.displayNo),
            subtitle: Text(
              [
                if (r.receiverName != null) r.receiverName!,
                if (r.toCity != null) 'To ${r.toCity}',
                '${(r.packages ?? 1) < 1 ? 1 : r.packages ?? 1} pkg',
              ].join(' · '),
            ),
            onChanged: (on) {
              if (on == true) {
                _addAll([_fromSummary(r)]);
              } else {
                setState(() {
                  _chosen.removeWhere((c) => c.id == r.id);
                  _message = null;
                });
              }
            },
          ),
      ],
    );
  }
}
