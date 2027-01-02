import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/session.dart';
import '../data/thc_repository.dart';

/// Who may add a hired vehicle: the backend's rule, mirrored by the web page.
bool canAddVehicle(Session? s) =>
    s != null && (s.roles.contains('COMPANY_ADMIN') || s.roles.contains('BRANCH_MANAGER') || s.can('VEHICLE_CREATE'));

/// Rupees with at most two decimals, as the backend accepts (`@Digits(fraction = 2)`).
final moneyFormatter = TextInputFormatter.withFunction((oldValue, newValue) {
  final text = RegExp(r'^\d{0,10}(\.\d{0,2})?').stringMatch(newValue.text) ?? '';
  if (text == newValue.text) return newValue;
  return TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
});

/// What the hired vehicle costs for this trip.
class HireChargeField extends StatelessWidget {
  const HireChargeField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('hire-charge'),
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [moneyFormatter],
    decoration: const InputDecoration(labelText: 'Vehicle charge (optional)', hintText: '0.00', prefixText: '₹ '),
  );
}

/// "Hired Vehicle" link that opens a small form and saves a vehicle on the spot.
/// Shows nothing to a user who may not add one.
class HiredVehicleForm extends ConsumerStatefulWidget {
  const HiredVehicleForm({super.key, required this.onAdded, this.onOpenChanged});

  final ValueChanged<Vehicle> onAdded;

  /// Told when the form opens or closes, so the page can refuse to go on with one unsaved.
  final ValueChanged<bool>? onOpenChanged;

  @override
  ConsumerState<HiredVehicleForm> createState() => _HiredVehicleFormState();
}

class _HiredVehicleFormState extends ConsumerState<HiredVehicleForm> {
  bool _open = false;
  bool _saving = false;
  final _number = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    _note.dispose();
    super.dispose();
  }

  void _setOpen(bool open) {
    setState(() => _open = open);
    widget.onOpenChanged?.call(open);
  }

  Future<void> _save() async {
    // Same as the web: upper case, no spaces, so 'mh12 ab 1234' matches 'MH12AB1234'.
    final number = _number.text.toUpperCase().replaceAll(RegExp(r'\s'), '');
    if (number.isEmpty || number.length > 30 || _saving) {
      showWarning(context, 'Enter the vehicle no. (up to 30 characters).');
      return;
    }
    setState(() => _saving = true);
    try {
      final v = await ref.read(thcRepositoryProvider).addHiredVehicle(number: number, description: _note.text);
      if (!mounted) return;
      _number.clear();
      _note.clear();
      _setOpen(false);
      widget.onAdded(v);
      showSuccess(context, 'Vehicle ${v.number} added and selected.');
    } on ApiException catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!canAddVehicle(ref.watch(sessionProvider))) return const SizedBox.shrink();
    if (!_open) {
      // A clear button, not a plain link: the owner could not find where to type the vehicle no.
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        onPressed: () => _setOpen(true),
        icon: const Icon(Icons.add),
        label: const Text('Add hired vehicle (vehicle no.)'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('new-vehicle-number'),
          controller: _number,
          maxLength: 30,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Vehicle no. *', hintText: 'e.g. MH12AB1234', counterText: ''),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _note,
          maxLength: 500,
          decoration: const InputDecoration(
            labelText: 'Description (optional)',
            hintText: 'e.g. owner or vehicle type',
            counterText: '',
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _saving ? null : () => _setOpen(false),
                child: const Text('Cancel'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save vehicle'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
