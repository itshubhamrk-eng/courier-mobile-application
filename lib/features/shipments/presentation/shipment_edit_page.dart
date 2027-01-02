import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/ui.dart';
import '../application/shipment_edit.dart';
import '../data/shipment_repository.dart';

/// What Edit Shipment loads: the booked shipment, its invoice numbers and its charges,
/// all needed to send the full replacement back without wiping anything.
typedef _EditSource = ({Map<String, dynamic> raw, Map<String, String> invoices, Map<String, dynamic> charges});

/// Edit Shipment for hub logins on a Booked shipment: sender, receiver and, with one item,
/// pieces, weight and value. Everything else is sent back as booked (see [shipmentUpdateBody]).
class ShipmentEditPage extends ConsumerStatefulWidget {
  const ShipmentEditPage({super.key, required this.shipmentId});

  final String shipmentId;

  @override
  ConsumerState<ShipmentEditPage> createState() => _ShipmentEditPageState();
}

class _ShipmentEditPageState extends ConsumerState<ShipmentEditPage> {
  final _form = GlobalKey<FormState>();
  final _c = {
    for (final k in const [
      'senderName',
      'senderAddress',
      'senderContact',
      'receiverName',
      'receiverAddress',
      'receiverContact',
      'pieces',
      'weight',
      'declared',
    ])
      k: TextEditingController(),
  };
  late Future<_EditSource> _source = _load();
  bool _saving = false;

  Future<_EditSource> _load() async {
    final repo = ref.read(shipmentRepositoryProvider);
    final id = widget.shipmentId;
    final s = await repo.byId(id);
    final hasInvoice = ((s.raw['items'] as List?) ?? const []).any((i) => i is Map && i['invoiceId'] != null);
    final results = await Future.wait<Object>([
      hasInvoice ? repo.invoiceNumbers(id) : Future.value(<String, String>{}),
      repo.chargesRaw(id).catchError((Object _) => <String, dynamic>{}),
    ]);
    final raw = s.raw;
    String text(Object? v) => v == null ? '' : '$v';
    for (final k in const [
      'senderName',
      'senderAddress',
      'senderContact',
      'receiverName',
      'receiverAddress',
      'receiverContact',
    ]) {
      _c[k]!.text = text(raw[k]);
    }
    if (canEditParcel(raw)) {
      final item = (raw['items'] as List).single as Map;
      _c['pieces']!.text = text(item['quantity']);
      _c['weight']!.text = text(item['weight']);
      _c['declared']!.text = text(item['declaredValue']);
    }
    return (raw: raw, invoices: results[0] as Map<String, String>, charges: results[1] as Map<String, dynamic>);
  }

  void _reload() {
    final next = _load();
    setState(() {
      _source = next;
    });
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save(_EditSource src) async {
    if (_saving || !(_form.currentState?.validate() ?? false)) return;
    final parcel = canEditParcel(src.raw);
    final body = shipmentUpdateBody(
      raw: src.raw,
      invoiceNoById: src.invoices,
      charges: src.charges,
      edit: ShipmentEdit(
        senderName: _c['senderName']!.text,
        senderAddress: _c['senderAddress']!.text,
        senderContact: _c['senderContact']!.text,
        receiverName: _c['receiverName']!.text,
        receiverAddress: _c['receiverAddress']!.text,
        receiverContact: _c['receiverContact']!.text,
        pieces: parcel ? int.tryParse(_c['pieces']!.text.trim()) : null,
        weight: parcel ? num.tryParse(_c['weight']!.text.trim()) : null,
        declared: parcel ? num.tryParse(_c['declared']!.text.trim()) : null,
      ),
    );
    setState(() => _saving = true);
    try {
      await ref.read(shipmentRepositoryProvider).update(widget.shipmentId, body);
      if (!mounted) return;
      showSuccess(context, 'Shipment updated.');
      context.pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 409) {
        showWarning(context, 'This shipment changed since you opened it. Reloaded the latest; check and save again.');
        _reload();
      } else {
        showFailure(context, e);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_EditSource>(
    future: _source,
    builder: (context, snap) {
      final src = snap.data;
      final number = src == null
          ? ''
          : (src.raw['shipmentNumber'] as String? ?? src.raw['trackingNumber'] as String? ?? '');
      return Scaffold(
        appBar: AppBar(title: Text(src == null ? 'Edit shipment' : 'Edit $number')),
        bottomNavigationBar: src == null || snap.connectionState != ConnectionState.done
            ? null
            : SafeArea(
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  key: const ValueKey('edit-save'),
                  onPressed: _saving ? null : () => _save(src),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  icon: _saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_outlined),
                  label: const Text('Save changes'),
                ),
              ),
        body: ResponsiveBody(
          child: switch ((snap.connectionState, src, snap.error)) {
            (_, final s?, _) when snap.connectionState == ConnectionState.done => _body(s),
            (ConnectionState.done, _, final e?) => ErrorView(error: e, onRetry: () async => _reload()),
            _ => const LoadingView(),
          },
        ),
      );
    },
  );

  Widget _body(_EditSource src) {
    final parcel = canEditParcel(src.raw);
    String? required(String? v) => (v ?? '').trim().isEmpty ? 'Required' : null;
    String? phone(String? v) {
      final t = (v ?? '').trim();
      return t.isEmpty || RegExp(r'^\d{10}$').hasMatch(t) ? null : 'Enter 10 digits';
    }

    Widget field(
      String k,
      String label, {
      String? Function(String?)? validator,
      bool number = false,
      bool decimal = false,
      int lines = 1,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey('edit-$k'),
        controller: _c[k],
        decoration: InputDecoration(labelText: label),
        validator: validator,
        minLines: 1,
        maxLines: lines,
        keyboardType: number
            ? TextInputType.numberWithOptions(decimal: decimal)
            : (lines > 1 ? TextInputType.multiline : TextInputType.text),
        inputFormatters: number
            ? [FilteringTextInputFormatter.allow(decimal ? RegExp(r'[0-9.]') : RegExp(r'[0-9]'))]
            : null,
      ),
    );

    String? positive(String? v, {bool whole = false}) {
      final n = num.tryParse((v ?? '').trim());
      if (n == null || n <= 0) return 'Enter more than 0';
      if (whole && n != n.roundToDouble()) return 'Whole number';
      return null;
    }

    return Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: 'Sender',
            icon: Icons.person_outline,
            children: [
              field('senderName', 'Name', validator: required),
              field('senderAddress', 'Address', validator: required, lines: 3),
              field('senderContact', 'Mobile', validator: phone, number: true),
            ],
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Receiver',
            icon: Icons.place_outlined,
            children: [
              field('receiverName', 'Name', validator: required),
              field('receiverAddress', 'Address', validator: required, lines: 3),
              field('receiverContact', 'Mobile', validator: phone, number: true),
            ],
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Parcel',
            icon: Icons.inventory_2_outlined,
            children: [
              if (parcel) ...[
                field('pieces', 'Pieces', validator: (v) => positive(v, whole: true), number: true),
                field('weight', 'Weight (kg)', validator: positive, number: true, decimal: true),
                field('declared', 'Declared value (₹)', number: true, decimal: true),
                const Text('Charges are worked out again from the new weight.', style: TextStyle(fontSize: 12)),
              ] else
                const Text('This shipment has several items: pieces, weight and value can be changed on the website.'),
            ],
          ),
        ],
      ),
    );
  }
}
