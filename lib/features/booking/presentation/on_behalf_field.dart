import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../masters/data/masters.dart';
import '../application/on_behalf.dart';

/// Hub "Book on behalf of (optional)": opens a searchable list of branches, CPs and vendors.
/// Empty is a normal hub booking; the clear button empties it again.
class OnBehalfField extends StatelessWidget {
  const OnBehalfField({super.key, required this.options, required this.selectedName, required this.onChanged});

  final List<Branch> options;

  /// The picked branch's label, or null for none.
  final String? selectedName;

  /// A picked branch, or null when cleared.
  final ValueChanged<Branch?> onChanged;

  Future<void> _open(BuildContext context) async {
    final picked = await showModalBottomSheet<Branch>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _OnBehalfSheet(options: options),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => InkWell(
    key: const ValueKey('on-behalf-field'),
    onTap: () => _open(context),
    borderRadius: BorderRadius.circular(12),
    child: InputDecorator(
      isEmpty: selectedName == null,
      decoration: InputDecoration(
        isDense: true,
        labelText: 'Book on behalf of (optional)',
        prefixIcon: const Icon(Icons.storefront_outlined, size: 20),
        suffixIcon: selectedName == null
            ? const Icon(Icons.arrow_drop_down)
            : IconButton(
                key: const ValueKey('on-behalf-clear'),
                tooltip: 'Normal hub booking',
                icon: const Icon(Icons.close),
                onPressed: () => onChanged(null),
              ),
      ),
      child: Text(selectedName ?? '', overflow: TextOverflow.ellipsis),
    ),
  );
}

class _OnBehalfSheet extends StatefulWidget {
  const _OnBehalfSheet({required this.options});

  final List<Branch> options;

  @override
  State<_OnBehalfSheet> createState() => _OnBehalfSheetState();
}

class _OnBehalfSheetState extends State<_OnBehalfSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = q.isEmpty
        ? widget.options
        : widget.options.where((b) => onBehalfLabel(b).toLowerCase().contains(q)).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const ValueKey('on-behalf-search'),
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search branch, CP or vendor',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text(
                        widget.options.isEmpty ? 'Loading branches…' : 'No branch, CP or vendor matches.',
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) =>
                          ListTile(title: Text(onBehalfLabel(list[i])), onTap: () => Navigator.pop(context, list[i])),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
