import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/scanner_page.dart';
import '../../quick_scan/data/package_tally.dart';

/// Opens the continuous scanner. A provider so tests can feed codes without a camera.
typedef ManifestScanner = Future<void> Function(
  BuildContext context, {
  required String title,
  required ScanFeedback Function(String code) onCode,
});

final manifestScannerProvider = Provider<ManifestScanner>((ref) => ScannerPage.scanMany);

/// Secure-store key for the "Scan every piece" switch ('1' on, '0' off).
const everyPieceKey = 'manifest_scan_every_piece';

/// 9, 10 or 3-6: compact list of package numbers.
String missingPackages(List<int> n) {
  final out = <String>[];
  for (var i = 0; i < n.length; i++) {
    final start = n[i];
    while (i + 1 < n.length && n[i + 1] == n[i] + 1) {
      i++;
    }
    out.add(n[i] == start ? '$start' : '$start-${n[i]}');
  }
  return 'package ${out.join(', ')}';
}

/// What is stored against a shipment loaded short (server limit 500 characters).
String shortRemarks(PackageTally t, String note) {
  final base = 'Short shipment loaded: ${t.scanned.length} of ${t.quantity}. Missing ${missingPackages(t.missing)}.';
  final text = note.isEmpty ? base : '$base Note: $note';
  return text.length <= 500 ? text : text.substring(0, 500);
}

/// Asks for a note before a partly scanned shipment goes on the manifest. Pops the note, or null to keep scanning.
class ManifestShortDialog extends StatefulWidget {
  const ManifestShortDialog({super.key, required this.tally});

  final PackageTally tally;

  @override
  State<ManifestShortDialog> createState() => _ManifestShortDialogState();
}

class _ManifestShortDialogState extends State<ManifestShortDialog> {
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
      title: const Text('Short shipment out scan'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${t.trackingNumber}: ${t.scanned.length} of ${t.quantity} packages scanned.',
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
          style: FilledButton.styleFrom(backgroundColor: AppColors.warning, minimumSize: const Size(0, 44)),
          onPressed: () => Navigator.pop(context, _note.text.trim()),
          child: const Text('Out scan short'),
        ),
      ],
    );
  }
}
