// Scanned values. A shipment label's barcode / QR holds a package id
// (`<AWB>-001`, `<AWB>-002`, ...), same scheme as the web label print; a
// typed value is usually the AWB or the shipment number.

final _packageId = RegExp(r'^(.+)-(\d{3})$');

/// The AWB inside a package id, or null when [raw] is not one.
String? awbFromPackageId(String raw) => _packageId.firstMatch(raw.trim())?.group(1);

/// A tracking link (`https://.../track/<number>`) carries the number in its last path part.
String _fromLink(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.hasScheme || uri.pathSegments.isEmpty) return raw;
  final i = uri.pathSegments.indexOf('track');
  return i >= 0 && i + 1 < uri.pathSegments.length ? uri.pathSegments[i + 1] : uri.pathSegments.last;
}

/// Values a scan could mean, most specific first: itself, then its AWB.
List<String> scanCandidates(String raw) {
  final r = _fromLink(raw.trim());
  final awb = awbFromPackageId(r);
  return awb == null ? [r] : [r, awb];
}

/// True when a scanned or typed value names this shipment (case-insensitive).
bool matchesScan({required String trackingNumber, required String shipmentNumber, required String raw}) {
  final c = scanCandidates(raw).map((s) => s.toLowerCase());
  return c.contains(trackingNumber.toLowerCase()) || c.contains(shipmentNumber.toLowerCase());
}

/// `<shipment no.>-2`, `<shipment no.> 2` or `<shipment no.>-002`: the label prints the shipment
/// no. and the package number, not the AWB, so this is what someone types off a label the camera
/// cannot read.
final _typedPackage = RegExp(r'^(.+?)[\s/-]+(\d{1,3})$');

/// A typed `<shipment no.>-<package>` as that label's package id (`<AWB>-002`) when it names one
/// of [shipments]; any other value unchanged. A number that is itself a shipment wins.
String asPackageId(String raw, Iterable<({String trackingNumber, String shipmentNumber})> shipments) {
  final code = raw.trim();
  bool same(String a, String b) => a.toLowerCase() == b.toLowerCase();
  if (shipments.any((s) => same(s.trackingNumber, code) || same(s.shipmentNumber, code))) return code;
  final m = _typedPackage.firstMatch(code);
  if (m == null) return code;
  final name = m.group(1)!;
  for (final s in shipments) {
    if (same(s.shipmentNumber, name) || same(s.trackingNumber, name)) {
      return '${s.trackingNumber}-${m.group(2)!.padLeft(3, '0')}';
    }
  }
  return code;
}
