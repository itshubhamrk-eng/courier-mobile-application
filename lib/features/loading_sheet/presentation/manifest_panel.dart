import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../masters/data/masters.dart';
import '../data/loading_sheet_repository.dart';
import '../../../core/network/api_exception.dart';

/// Label shown for a destination in the Delivery Vendor picker, as on the web:
/// `name, city · Hub|CP|Branch|Vendor`.
String destinationLabel(Branch b) => '${b.label} · ${destinationKind(b.type)}';

/// Destinations for a manifest from [ownBranchId]: every other hub, branch and vendor, sorted by label.
List<Branch> destinationOptions(Iterable<Branch> all, String ownBranchId) =>
    all.where((b) => b.id != ownBranchId).toList()..sort((a, b) => a.label.compareTo(b.label));

/// Fetches the branch directory again (a vendor may have been added on the website since it was loaded),
/// so every screen reading [branchDirectoryProvider] gets the fresh list too.
Future<List<Branch>> reloadDestinations(WidgetRef ref, String ownBranchId) async {
  ref.invalidate(branchDirectoryProvider);
  return destinationOptions(await ref.read(branchDirectoryProvider.future), ownBranchId);
}

/// Delivery Vendor field: opens a searchable list of every hub, CP, branch and vendor.
class DestinationField extends StatelessWidget {
  const DestinationField({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.errorText,
    this.reload,
  });

  final List<Branch> options;
  final Branch? selected;
  final ValueChanged<Branch> onChanged;
  final String? errorText;

  /// Called each time the picker opens; its list replaces [options] in the open picker.
  final Future<List<Branch>> Function()? reload;

  Future<void> _open(BuildContext context) async {
    final picked = await showModalBottomSheet<Branch>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DestinationSheet(options: options, reload: reload),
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
      // Empty: the label sits in the box on its own; text here would print over it.
      child: Text(selected == null ? '' : destinationLabel(selected!), overflow: TextOverflow.ellipsis),
    ),
  );
}

class _DestinationSheet extends StatefulWidget {
  const _DestinationSheet({required this.options, this.reload});

  final List<Branch> options;
  final Future<List<Branch>> Function()? reload;

  @override
  State<_DestinationSheet> createState() => _DestinationSheetState();
}

class _DestinationSheetState extends State<_DestinationSheet> {
  String _q = '';
  late List<Branch> _options = widget.options;
  late bool _loading = widget.reload != null;
  String? _failed;

  @override
  void initState() {
    super.initState();
    // After the first frame: the reload invalidates a provider the page below is watching.
    if (widget.reload != null) WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      final fresh = await widget.reload!();
      if (mounted) setState(() => _options = fresh);
    } catch (e) {
      if (mounted) setState(() => _failed = reasonOf(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = q.isEmpty
        ? _options
        : _options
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
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (_failed != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  'Could not refresh the list. Showing the last one. $_failed',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text(
                        _loading ? 'Loading hubs, branches and vendors…' : 'No hub, branch or vendor matches.',
                      ),
                    )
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
