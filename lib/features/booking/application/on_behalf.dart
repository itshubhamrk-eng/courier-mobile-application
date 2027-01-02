import '../../masters/data/masters.dart';

/// Hub "Book on behalf of": the branches a hub can book for. Every branch, CP and vendor in the
/// directory (active ones only, as the server sends), never a hub; sorted by label.
List<Branch> onBehalfOptions(Iterable<Branch> all) =>
    all.where((b) => !b.isHub && b.id.isNotEmpty).toList()..sort((a, b) => a.label.compareTo(b.label));

/// A branch in the picker: its name (and city); a vendor says so, never with its code.
String onBehalfLabel(Branch b) => b.isVendor ? '${b.label} — Vendor' : b.label;

/// Shown under the picker once a branch is picked.
String onBehalfNote(String branch, String hub) =>
    'Booked for $branch: its wallet, rates and commission. Parcel stays at $hub.';
