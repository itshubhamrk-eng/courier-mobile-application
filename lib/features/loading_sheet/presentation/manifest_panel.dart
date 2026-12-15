import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../masters/data/masters.dart';
import '../data/loading_sheet_repository.dart';

/// Label shown for a destination in the Delivery Vendor picker, as on the web:
/// `name, city · Hub|CP|Branch|Vendor`.
String destinationLabel(Branch b) => '${b.label} · ${destinationKind(b.type)}';

/// Delivery Vendor field: opens a searchable list of every hub, CP, branch and vendor.
class DestinationField extends StatelessWidget {
  const DestinationField({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.errorText,
  });

  final List<Branch> options;
  final Branch? selected;
  final ValueChanged<Branch> onChanged;
  final String? errorText;

  Future<void> _open(BuildContext context) async {
    final picked = await showModalBottomSheet<Branch>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DestinationSheet(options: options),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => InkWell(
    key: const ValueKey('destination-field'),
    onTap: () => _open(context),
    borderRadius: BorderRadius.circular(14),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: 'Delivery Vendor *',
        prefixIcon: const Icon(Icons.local_shipping_outlined),
        suffixIcon: const Icon(Icons.arrow_drop_down),
        errorText: errorText,
      ),
      isEmpty: selected == null,
      child: Text(
        selected == null ? 'Search hub, branch or vendor…' : destinationLabel(selected!),
        overflow: TextOverflow.ellipsis,
        style: selected == null ? const TextStyle(color: AppColors.textSecondary) : null,
      ),
    ),
  );
}

class _DestinationSheet extends StatefulWidget {
  const _DestinationSheet({required this.options});

  final List<Branch> options;

  @override
  State<_DestinationSheet> createState() => _DestinationSheetState();
}

class _DestinationSheetState extends State<_DestinationSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = q.isEmpty
        ? widget.options
        : widget.options
              .where((b) => destinationLabel(b).toLowerCase().contains(q) || b.code.toLowerCase().contains(q))
              .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search hub, branch or vendor',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(child: Text('No hub, branch or vendor matches.'))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) => ListTile(
                        title: Text(list[i].label),
                        trailing: Text(destinationKind(list[i].type)),
                        onTap: () => Navigator.pop(context, list[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
