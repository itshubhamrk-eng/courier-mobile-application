import 'package_tally.dart';

/// Shipments and packages counted from scanned labels. Kept on the phone only: counting
/// changes nothing on the server.
class ScanCount {
  /// The one being scanned first, then the earlier ones.
  final List<PackageTally> shipments = [];

  int get packages => shipments.fold(0, (n, t) => n + t.scanned.length);

  int get missing => shipments.fold(0, (n, t) => n + t.missing.length);

  /// Counts [raw] when it is a label of a shipment already in the count; null when it is not.
  ({PackageTally tally, ScanAck ack})? scan(String raw) {
    for (final t in shipments) {
      final ack = t.scan(raw);
      if (ack == ScanAck.wrongShipment) continue;
      shipments
        ..remove(t)
        ..insert(0, t);
      return (tally: t, ack: ack);
    }
    return null;
  }

  /// Counts [raw] for [found], the shipment the server gave for it. It joins the count only when
  /// a package was counted, so a shipment never shows with zero packages.
  ({PackageTally tally, ScanAck ack}) scanNew(String raw, PackageTally found) {
    // Another label of the same shipment may have been looked up meanwhile.
    final known = shipments.where((t) => t.trackingNumber == found.trackingNumber).firstOrNull;
    if (known != null) return scan(raw) ?? (tally: known, ack: ScanAck.wrongShipment);
    final ack = found.scan(raw);
    if (ack == ScanAck.added) shipments.insert(0, found);
    return (tally: found, ack: ack);
  }
}
