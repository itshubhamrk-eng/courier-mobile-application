import '../../../core/scan_code.dart';
import '../../../core/widgets/scanner_page.dart' show ScanFeedback;
import '../../quick_scan/data/package_tally.dart';
import '../../shipments/data/shipment_models.dart';

/// Tracks which shipments (and pieces) were physically scanned on Manifest Create,
/// so only those are sent as out-scanned. Hand-ticked shipments are never out-scanned.
class ManifestScanSession {
  /// When true a shipment counts only once every piece is scanned; otherwise any label does.
  bool everyPiece = false;

  /// Id of the shipment the last [onCode] newly recorded, else null.
  String? lastAddedId;

  final Map<String, PackageTally> _tallies = {};
  final Set<String> _scanned = {};

  bool isScanned(String shipmentId) => _scanned.contains(shipmentId);

  PackageTally? tallyOf(String shipmentId) => _tallies[shipmentId];

  void forget(String shipmentId) {
    _tallies.remove(shipmentId);
    _scanned.remove(shipmentId);
  }

  ScanFeedback onCode(String raw, List<ShipmentSummary> eligible) {
    lastAddedId = null;
    ShipmentSummary? s;
    for (final e in eligible) {
      if (matchesScan(trackingNumber: e.trackingNumber, shipmentNumber: e.shipmentNumber, raw: raw)) {
        s = e;
        break;
      }
    }
    if (s == null) return ScanFeedback('${raw.trim()} is not eligible for this manifest.');

    final tally = _tallies.putIfAbsent(
      s.id,
      () =>
          PackageTally(trackingNumber: s!.trackingNumber, shipmentNumber: s.shipmentNumber, quantity: s.packages ?? 1),
    );
    final ack = tally.scan(raw);

    if (everyPiece) {
      switch (ack) {
        case ScanAck.added:
          _scanned.add(s.id);
          lastAddedId = s.id;
          return ScanFeedback(
            '${s.trackingNumber}: ${tally.scanned.length} of ${tally.quantity} scanned.',
            ok: true,
            finished: false,
          );
        case ScanAck.duplicate:
          return const ScanFeedback('Already scanned.');
        case ScanAck.needsPackage:
          return ScanFeedback('Scan a package label (e.g. ${tally.packageId(1)}) for ${s.trackingNumber}.');
        case ScanAck.outOfRange:
          return ScanFeedback('That package number is out of range for ${s.trackingNumber}.');
        case ScanAck.wrongShipment:
          return ScanFeedback('${raw.trim()} is not eligible for this manifest.');
      }
    }

    // Single mode: any label of the shipment marks it scanned.
    if (_scanned.contains(s.id)) return const ScanFeedback('Already scanned.');
    _scanned.add(s.id);
    lastAddedId = s.id;
    return ScanFeedback('${s.trackingNumber} scanned.', ok: true);
  }

  /// Selected ids to send as out-scanned: scanned, still selected, and (every-piece) complete.
  List<String> outScanIds(Set<String> selected) => [
    for (final id in selected)
      if (_scanned.contains(id) && (!everyPiece || (_tallies[id]?.complete ?? false))) id,
  ];

  /// Every-piece mode: selected, partly scanned shipments still missing pieces.
  List<PackageTally> incomplete(Set<String> selected) => everyPiece
      ? [
          for (final id in selected)
            if (_scanned.contains(id) && _tallies[id] != null && !_tallies[id]!.complete) _tallies[id]!,
        ]
      : const [];
}
