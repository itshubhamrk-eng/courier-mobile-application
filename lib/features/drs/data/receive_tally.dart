import '../../../core/scan_code.dart';
import '../../../core/widgets/scanner_page.dart' show ScanFeedback;
import '../../quick_scan/data/package_tally.dart';
import '../../shipments/data/shipment_models.dart';

/// A typed `<shipment no.>-2` or `<shipment no.> 2`: the label prints the shipment no. and the
/// package number, not the AWB, so this is what someone reads off a label the camera cannot.
final _typedPackage = RegExp(r'^(.+?)[\s/-]+(\d{1,3})$');

/// Manifest receive, package by package, as the web In Scan does it: every package label of a
/// shipment must be scanned for it to be received. What is sent is every shipment on the
/// manifest plus the labels scanned; the server receives the complete ones and keeps the short
/// ones Dispatched on the Short Shipment Report (with a shortage ticket).
class ManifestReceiveTally {
  ManifestReceiveTally({required this.manifestNumber, required this.shipments})
    : _tallies = {
        for (final s in shipments)
          s.trackingNumber: PackageTally(
            trackingNumber: s.trackingNumber,
            shipmentNumber: s.shipmentNumber,
            quantity: s.packages ?? 1,
          ),
      };

  final String manifestNumber;
  final List<ShipmentSummary> shipments;
  final Map<String, PackageTally> _tallies;

  PackageTally tallyOf(ShipmentSummary s) => _tallies[s.trackingNumber]!;

  int get packagesTotal => _tallies.values.fold(0, (a, t) => a + t.quantity);
  int get packagesScanned => _tallies.values.fold(0, (a, t) => a + t.scanned.length);
  bool get anyScanned => packagesScanned > 0;

  List<ShipmentSummary> get complete => shipments.where((s) => tallyOf(s).complete).toList();

  /// Shipments not fully scanned (none or only some of their packages).
  List<ShipmentSummary> get short => shipments.where((s) => !tallyOf(s).complete).toList();

  bool get allComplete => short.isEmpty;

  /// Package ids (`<AWB>-001`) of every scanned label, for the server.
  List<String> get scannedPackages => [
    for (final s in shipments)
      for (final n in tallyOf(s).scanned.toList()..sort()) tallyOf(s).packageId(n),
  ];

  void clear() {
    for (final t in _tallies.values) {
      t.scanned.clear();
    }
  }

  /// Counts one scanned or typed value and says what happened.
  ScanFeedback scan(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return const ScanFeedback('Nothing scanned.');
    var value = code;
    var s = _find(code);
    if (s == null) {
      final m = _typedPackage.firstMatch(code);
      final named = m == null ? null : _find(m.group(1)!);
      if (named != null) {
        s = named;
        value = tallyOf(named).packageId(int.parse(m!.group(2)!));
      }
    }
    if (s == null) return ScanFeedback('$code is not on manifest $manifestNumber');
    final t = tallyOf(s);
    switch (t.scan(value)) {
      case ScanAck.added:
        if (!t.complete) {
          return ScanFeedback('${s.displayNo}: ${t.scanned.length} of ${t.quantity} packages', ok: true);
        }
        final done = complete.length;
        return ScanFeedback('${s.displayNo} received ($done of ${shipments.length})', ok: true, finished: allComplete);
      case ScanAck.duplicate:
        return ScanFeedback(
          t.quantity == 1 ? '${s.displayNo} already received' : 'That package of ${s.displayNo} is already scanned',
          ok: true,
        );
      case ScanAck.needsPackage:
        return ScanFeedback('${s.displayNo} has ${t.quantity} packages: scan each package label');
      case ScanAck.outOfRange:
        return ScanFeedback('${s.displayNo} has only ${t.quantity} packages');
      case ScanAck.wrongShipment:
        return ScanFeedback('$code is not on manifest $manifestNumber');
    }
  }

  ShipmentSummary? _find(String raw) => shipments
      .where((x) => matchesScan(trackingNumber: x.trackingNumber, shipmentNumber: x.shipmentNumber, raw: raw))
      .firstOrNull;
}
