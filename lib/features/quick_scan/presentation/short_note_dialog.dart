import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/package_tally.dart';
import '../data/short_note.dart';

/// Asks for a note before a partly scanned shipment is received or out scanned.
/// Pops the note, or null to keep scanning. [showAwb] names the shipment (for several in a row).
class ShortNoteDialog extends StatefulWidget {
  const ShortNoteDialog({
    super.key,
    required this.tally,
    required this.title,
    required this.confirmLabel,
    this.showAwb = false,
  });

  final PackageTally tally;
  final String title;
  final String confirmLabel;
  final bool showAwb;

  @override
  State<ShortNoteDialog> createState() => _ShortNoteDialogState();
}

class _ShortNoteDialogState extends State<ShortNoteDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tally;
    return AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 40),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.showAwb ? '${t.displayNo}: ' : ''}${t.scanned.length} of ${t.quantity} packages scanned.',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text('Missing: ${missingPackages(t.missing)}', style: const TextStyle(color: AppColors.danger)),
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              maxLength: 300,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(labelText: 'Note', hintText: 'Why is it short?'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep scanning')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.amber,
            foregroundColor: AppColors.textPrimary,
            minimumSize: const Size(0, 44),
          ),
          onPressed: () => Navigator.pop(context, _note.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
