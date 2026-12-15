import 'package_tally.dart';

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

/// What is stored against a short shipment; [verb] is 'received' or 'loaded'. Server limit 500 characters.
String shortRemarks(PackageTally t, String note, {required String verb}) {
  final base = 'Short shipment $verb: ${t.scanned.length} of ${t.quantity}. Missing ${missingPackages(t.missing)}.';
  final text = note.isEmpty ? base : '$base Note: $note';
  return text.length <= 500 ? text : text.substring(0, 500);
}
