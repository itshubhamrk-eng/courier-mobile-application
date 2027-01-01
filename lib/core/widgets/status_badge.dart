import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Label and colour for a courier-service `ShipmentStatus` (or exception / POD
/// entry status). Unknown values are shown as sent, never guessed.
({String label, Color color}) statusStyle(String status) => switch (status) {
  'BOOKED' => (label: 'Booked', color: AppColors.neutral),
  'READY_FOR_MANIFEST' => (label: 'Ready for Manifest', color: AppColors.neutral),
  'MANIFEST_CREATED' => (label: 'Manifest Created', color: AppColors.info),
  'DISPATCHED' => (label: 'Dispatched', color: AppColors.info),
  'IN_SCAN' => (label: 'Received', color: AppColors.info),
  'OUT_FOR_DELIVERY' => (label: 'Out for Delivery', color: AppColors.info),
  'DELIVERED' => (label: 'Delivered', color: AppColors.success),
  'RETURNED' || 'RTO' => (label: 'Returned (RTO)', color: AppColors.danger),
  'CANCELLED' => (label: 'Cancelled', color: AppColors.neutral),
  'NOT_DELIVERED' => (label: 'Delivery Failed', color: AppColors.danger),
  'ON_HOLD' => (label: 'On Hold', color: AppColors.warning),
  'MISROUTED' || 'WRONG_DESTINATION' => (label: 'Misrouted', color: AppColors.danger),
  'MISSING' => (label: 'Missing', color: AppColors.danger),
  'DAMAGED' => (label: 'Damaged', color: AppColors.danger),
  'SHORT' => (label: 'Short Received', color: AppColors.danger),
  'RESOLVED' => (label: 'Exception Resolved', color: AppColors.success),
  'CREATED' => (label: 'Created', color: AppColors.neutral),
  // Vendor pickups, earnings and statements.
  'REQUESTED' => (label: 'Requested', color: AppColors.neutral),
  'ASSIGNED' => (label: 'Assigned', color: AppColors.warning),
  'ACCEPTED' => (label: 'Accepted', color: AppColors.info),
  'OUT_FOR_PICKUP' => (label: 'Out for Pickup', color: AppColors.warning),
  'PICKED_UP' => (label: 'Picked Up', color: AppColors.info),
  'ACCRUED' => (label: 'Earned', color: AppColors.success),
  'UNRATED' => (label: 'No Rate', color: AppColors.warning),
  // Not a status: marks a credit shipment booked before its customer has a rate.
  'RATE_NOT_SET' => (label: 'Rate not set', color: AppColors.warning),
  // Not a status: marks a shipment booked at the customer, still to be received at the hub.
  'AT_CUSTOMER' => (label: 'At customer', color: AppColors.orange),
  'BILLED' => (label: 'Billed', color: AppColors.info),
  'DRAFT' => (label: 'Draft', color: AppColors.neutral),
  'PAID' => (label: 'Paid', color: AppColors.success),
  'COMPLETED' => (label: 'Completed', color: AppColors.success),
  // Wallet: recharge attempts, top-up requests, wallet state, bank settlement.
  'PENDING' => (label: 'Pending', color: AppColors.warning),
  'SUCCESS' => (label: 'Success', color: AppColors.success),
  'FAILED' => (label: 'Failed', color: AppColors.danger),
  'APPROVED' => (label: 'Approved', color: AppColors.success),
  'REJECTED' => (label: 'Rejected', color: AppColors.danger),
  'ACTIVE' => (label: 'Active', color: AppColors.success),
  'INACTIVE' => (label: 'Inactive', color: AppColors.neutral),
  'SUSPENDED' => (label: 'Suspended', color: AppColors.warning),
  'CLOSED' => (label: 'Closed', color: AppColors.neutral),
  'AWAITING' => (label: 'Awaiting settlement', color: AppColors.warning),
  'SETTLED' => (label: 'Settled to bank', color: AppColors.success),
  _ => (label: status, color: AppColors.neutral),
};

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context) {
    final style = statusStyle(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: AppColors.tint(style.color), borderRadius: BorderRadius.circular(20)),
      child: Text(
        style.label,
        style: TextStyle(color: AppColors.onTint(style.color), fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}
