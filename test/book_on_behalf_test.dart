import 'package:branch_ops/features/booking/application/booking_draft.dart';
import 'package:branch_ops/features/booking/application/on_behalf.dart';
import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const pune = Branch(id: 'hub-1', code: 'PUNH', name: 'Pune Hub', type: 'HUB');
  const satara = Branch(id: 'br-sat', code: 'SAT', name: 'Satara', type: 'BRANCH');
  const cp = Branch(id: 'cp-1', code: 'CP1', name: 'Akola CP', type: 'CHANNEL_PARTNER');
  const vendor = Branch(id: 'vnd', code: 'VND-HYD', name: 'Hyderabad Express', type: vendorBranchType);

  test('options: every branch, CP and vendor, never a hub, sorted', () {
    expect(onBehalfOptions([satara, pune, vendor, cp]).map((b) => b.id), ['cp-1', 'vnd', 'br-sat']);
  });

  test('labels: vendors say so, with no code', () {
    expect(onBehalfLabel(satara), 'Satara');
    expect(onBehalfLabel(vendor), 'Hyderabad Express — Vendor');
  });

  test('note names the branch and the hub', () {
    expect(
      onBehalfNote('Satara', 'Pune Hub'),
      'Booked for Satara: its wallet, rates and commission. Parcel stays at Pune Hub.',
    );
  });

  test('request: onBehalfOfBranchId only when picked, bookingBranchId stays the hub', () {
    const d = BookingDraft(onBehalfOfBranchId: 'br-sat', onBehalfOfName: 'Satara');
    final r = d.toCreateRequest('hub-1', ewayThreshold: null);
    expect([r['bookingBranchId'], r['onBehalfOfBranchId']], ['hub-1', 'br-sat']);
    expect(
      const BookingDraft().toCreateRequest('hub-1', ewayThreshold: null).containsKey('onBehalfOfBranchId'),
      isFalse,
    );
  });

  test('kept for the next parcel; cleared on demand', () {
    const d = BookingDraft(onBehalfOfBranchId: 'br-sat', onBehalfOfName: 'Satara');
    expect(d.afterBooking().onBehalfOfBranchId, 'br-sat');
    expect(d.afterBooking().onBehalfOfName, 'Satara');
    final cleared = d.copyWith(onBehalfOfBranchId: null, onBehalfOfName: null);
    expect([cleared.onBehalfOfBranchId, cleared.onBehalfOfName], [null, null]);
  });
}
