import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/package_tally.dart';

/// A shipment's package labels split into "Not scanned" and "Scanned", so staff
/// can see which pieces are still to be found.
class PackageLabelList extends StatelessWidget {
  const PackageLabelList({super.key, required this.tally, this.dense = false});

  final PackageTally tally;

  /// Smaller chips, for a row in a list.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final missing = tally.missingLabels;
    final scanned = [
      for (var n = 1; n <= tally.quantity; n++)
        if (tally.scanned.contains(n)) tally.packageLabel(n),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (missing.isNotEmpty)
          _Group(
            key: const Key('labels-missing'),
            title: 'Not scanned (${missing.length})',
            labels: missing,
            scanned: false,
            dense: dense,
          ),
        if (missing.isNotEmpty && scanned.isNotEmpty) SizedBox(height: dense ? 6 : 10),
        if (scanned.isNotEmpty)
          _Group(
            key: const Key('labels-scanned'),
            title: 'Scanned (${scanned.length})',
            labels: scanned,
            scanned: true,
            dense: dense,
          ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({super.key, required this.title, required this.labels, required this.scanned, required this.dense});

  final String title;
  final List<String> labels;
  final bool scanned;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final color = scanned ? AppColors.success : AppColors.danger;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: dense ? 12 : 13, fontWeight: FontWeight.w700, color: color),
        ),
        SizedBox(height: dense ? 4 : 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final label in labels)
              Container(
                padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 3 : 5),
                decoration: BoxDecoration(
                  color: scanned ? const Color(0xFFE1F5EE) : Colors.white,
                  border: Border.all(color: scanned ? AppColors.success : const Color(0xFFD3D1C7)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      scanned ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: dense ? 13 : 15,
                      color: scanned ? AppColors.success : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: dense ? 11 : 12,
                        fontWeight: FontWeight.w600,
                        color: scanned ? const Color(0xFF085041) : AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
