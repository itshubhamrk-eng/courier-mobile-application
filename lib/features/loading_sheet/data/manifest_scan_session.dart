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
    final code = asPackageId(raw, eligible.map((e) => e.scanKey));
    for (final e in eligible) {
      if (matchesScan(trackingNumber: e.trackingNumber, shipmentNumber: e.shipmentNumber, raw: code)) {
        s = e;
        break;
      }
    }
    if (s == null) return const ScanFeedback('This shipment is not eligible for this manifest.');

    final tally = _tallies.putIfAbsent(
      s.id,
      () =>
          PackageTally(trackingNumber: s!.trackingNumber, shipmentNumber: s.shipmentNumber, quantity: s.packages ?? 1),
    );
    final ack = tally.scan(code);

    if (everyPiece) {
      switch (ack) {
        case ScanAck.added:
          _scanned.add(s.id);
          lastAddedId = s.id;
          return ScanFeedback(
            '${s.displayNo}: ${tally.scanned.length} of ${tally.quantity} scanned.',
            ok: true,
            finished: false,
          );
        case ScanAck.duplicate:
          return const ScanFeedback('Already scanned.');
        case ScanAck.needsPackage:
          return ScanFeedback('Scan a package label, or type ${s.displayNo}-1, for ${s.displayNo}.');
        case ScanAck.outOfRange:
          return ScanFeedback('That package number is out of range for ${s.displayNo}.');
        case ScanAck.wrongShipment:
          return const ScanFeedback('This shipment is not eligible for this manifest.');
      }
    }

    // Single mode: any label of the shipment marks it scanned.
    if (_scanned.contains(s.id)) return const ScanFeedback('Already scanned.');
    _scanned.add(s.id);
    lastAddedId = s.id;
    return ScanFeedback('${s.displayNo} scanned.', ok: true);
  }

  /// Selected ids to send as out-scanned with the create: scanned, still selected, and every
  /// package label scanned. The server records every package of a listed shipment as loaded,
  /// so a shipment with labels still unscanned never goes here, in either mode.
  List<String> outScanIds(Set<String> selected) => [
    for (final id in selected)
      if (_scanned.contains(id) && (_tallies[id]?.complete ?? false)) id,
  ];

  /// Selected, scanned shipments with package labels still unscanned (either mode). Only the
  /// labels in their tallies may be out-scanned.
  List<PackageTally> partial(Set<String> selected) => [
    for (final id in selected)
      if (_scanned.contains(id) && _tallies[id] != null && !_tallies[id]!.complete) _tallies[id]!,
  ];

  /// Every-piece mode: selected, partly scanned shipments still missing pieces.
  List<PackageTally> incomplete(Set<String> selected) => everyPiece
      ? [
          for (final id in selected)
            if (_scanned.contains(id) && _tallies[id] != null && !_tallies[id]!.complete) _tallies[id]!,
        ]
      : const [];
}
