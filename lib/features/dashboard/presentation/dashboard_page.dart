import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/action_tiles.dart';
import '../../../core/widgets/stat_card.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../drs/presentation/delivery_page.dart';
import '../../loading_sheet/presentation/new_loading_sheet_page.dart';
import '../../masters/data/masters.dart';
import '../data/dashboard_repository.dart';
import '../../shell/branch_header.dart';
import '../../quick_scan/data/quick_scan_repository.dart';
import '../../vendor/data/vendor_repository.dart';
import '../../vendor/presentation/vendor_dashboard.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(isVendorProvider)) return const VendorDashboardPage();
    final counts = ref.watch(dashboardCountsProvider);

    Future<void> refresh() {
      ref.invalidate(branchWalletProvider);
      ref.invalidate(incomingSheetsProvider);
      return ref.refresh(dashboardCountsProvider.future);
    }

    return Scaffold(
      body: ResponsiveBody(
        child: RefreshIndicator(
          onRefresh: refresh,
          child: switch (counts) {
            AsyncData(:final value) => _Body(counts: value),
            AsyncError(:final error) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                SizedBox(
                  height: 420,
                  child: ErrorView(error: error, onRetry: refresh),
                ),
              ],
            ),
            _ => const LoadingView(message: 'Loading branch figures…'),
          },
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.counts});

  final DashboardCounts counts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    bool can(String p) => session?.can(p) ?? false;
    final branch = (ref.watch(branchNamesProvider).value ?? const {})[session?.operatingBranchId];
    void open(String route) => context.push(route);

    final scan = ref.watch(quickScanAccessProvider);
    final canReceive = can(Permissions.manifestRead);
    // Null while loading or when it could not be read: the button then shows no number.
    final coming = canReceive ? ref.watch(incomingSheetsProvider).value?.length : null;

    final main = <MainAction>[
      if (can(Permissions.shipmentCreate))
        MainAction(
          'Book Shipment',
          'New parcel',
          Icons.add_box_outlined,
          AppColors.accent,
          () => open('/bookings/new'),
          filled: true,
        ),
      if (can(Permissions.manifestCreate))
        MainAction(
          manifestCreateLabel(session),
          _note(counts.pendingLoading, (n) => '$n waiting to load', none: 'Nothing waiting', unknown: 'Load a vehicle'),
          Icons.local_shipping_outlined,
          AppColors.indigo,
          () => open('/loading-sheets/new'),
        ),
      if (canReceive)
        MainAction(
          'Manifest Receive',
          _note(
            coming,
            (n) => n == 1 ? '1 manifest coming' : '$n manifests coming',
            none: 'Nothing coming',
            unknown: 'In-scan arrivals',
          ),
          Icons.move_to_inbox_outlined,
          AppColors.green,
          // A bottom tab: switch to it, as the side menu does.
          () => context.go('/delivery'),
        ),
      if (can(Permissions.deliveryUpload))
        MainAction(
          'Upload POD',
          _note(counts.pendingPod, (n) => '$n pending', none: 'All uploaded', unknown: 'Delivery photo'),
          Icons.photo_camera_outlined,
          AppColors.orange,
          () => open('/pod'),
        ),
    ];
    final more = <MoreAction>[
      if (can(Permissions.shipmentRead)) const MoreAction('Track Shipment', Icons.search, '/track', AppColors.cyan),
      if (can(Permissions.shipmentRead))
        const MoreAction('Scan & Count', Icons.pin_outlined, '/scan-count', AppColors.primary),
      if (can(Permissions.shipmentRead))
        const MoreAction('Bulk Label Print', Icons.print_outlined, '/labels/bulk', AppColors.teal),
      if (scan.inScan) const MoreAction('Quick In-scan', Icons.qr_code_scanner, '/quick-scan/in', AppColors.green),
      if (scan.outScan) const MoreAction('Quick Out Scan', Icons.outbox_outlined, '/quick-scan/out', AppColors.orange),
      if (can(Permissions.manifestDispatch))
        const MoreAction('Manifest Finalize', Icons.fact_check_outlined, '/thc', AppColors.teal),
      if (can(Permissions.deliveryAssign))
        const MoreAction('Generate DRS', Icons.assignment_outlined, '/drs/new', AppColors.purple),
    ];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        _TodayStrip(branch: branch, counts: counts),
        if (counts.failures.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Some figures could not be loaded (${counts.failures.first.message}). Pull down to retry.',
              style: const TextStyle(color: AppColors.danger),
            ),
          ),
        if (main.isNotEmpty) ...[const SizedBox(height: 12), MainActions(actions: main)],
        if (more.isNotEmpty) ...[const _Heading('More actions'), MoreActions(actions: more)],
        const SizedBox(height: 16),
        _AllCounts(counts: counts),
      ],
    );
  }

  /// Second line of a big button: the pending number, or words when it is zero or unknown.
  static String _note(int? n, String Function(int) some, {required String none, required String unknown}) =>
      switch (n) {
        null => unknown,
        0 => none,
        _ => some(n),
      };
}

/// Every branch count, folded away below the buttons.
class _AllCounts extends StatelessWidget {
  const _AllCounts({required this.counts});

  final DashboardCounts counts;

  @override
  Widget build(BuildContext context) {
    void open(String route) => context.push(route);
    return Material(
      color: AppColors.surface,
      elevation: 1.5,
      shadowColor: AppColors.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(Icons.bar_chart, color: AppColors.primary),
        title: const Text('All counts and pending work', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        children: [
          const _Heading('Booking & loading', color: AppColors.primary),
          _Grid(
            children: [
              StatCard(
                label: "Today's bookings",
                value: counts.todayBookings,
                icon: Icons.inventory_2_outlined,
                color: AppColors.primary,
                onTap: () => open('/bookings'),
              ),
              StatCard(
                label: 'Waiting for loading',
                value: counts.pendingLoading,
                icon: Icons.pending_actions_outlined,
                color: AppColors.orange,
                onTap: () => open('/loading-sheets/new'),
              ),
              StatCard(
                label: 'Open manifests',
                value: counts.loadingSheetsOpen,
                icon: Icons.list_alt_outlined,
                color: AppColors.indigo,
                onTap: () => open('/loading-sheets'),
              ),
            ],
          ),
          const _Heading('On the road', color: AppColors.teal),
          _Grid(
            children: [
              StatCard(
                label: 'Pending dispatch',
                value: counts.pendingDispatch,
                icon: Icons.schedule_send_outlined,
                color: AppColors.amber,
                onTap: () => open('/thc'),
              ),
              StatCard(
                label: 'Dispatched manifests',
                value: counts.thcInTransit,
                icon: Icons.local_shipping_outlined,
                color: AppColors.teal,
                onTap: () => open('/loading-sheets'),
              ),
              StatCard(
                label: 'Waiting for DRS',
                value: counts.pendingDrs,
                icon: Icons.assignment_ind_outlined,
                color: AppColors.purple,
                onTap: () => open('/drs/new'),
              ),
            ],
          ),
          const _Heading('Delivery', color: AppColors.green),
          _Grid(
            children: [
              StatCard(
                label: 'Out for delivery',
                value: counts.outForDelivery,
                icon: Icons.delivery_dining_outlined,
                color: AppColors.cyan,
                onTap: () => open('/delivery?tab=runs'),
              ),
              StatCard(
                label: 'Delivered today',
                value: counts.deliveredToday,
                icon: Icons.task_alt,
                color: AppColors.green,
                onTap: () => open('/delivery?tab=runs'),
              ),
              StatCard(
                label: 'POD to upload',
                value: counts.pendingPod,
                icon: Icons.photo_camera_outlined,
                color: AppColors.pink,
                onTap: () => open('/pod'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// White strip on top: branch, date and today's three headline figures.
class _TodayStrip extends StatelessWidget {
  const _TodayStrip({required this.branch, required this.counts});

  final Branch? branch;
  final DashboardCounts counts;

  @override
  Widget build(BuildContext context) {
    Widget figure(int? v, String label, String route) => Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => context.push(route),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Column(
            children: [
              Text(
                v?.toString() ?? '–',
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.primary),
              ),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );

    return Material(
      key: const Key('today-strip'),
      color: AppColors.surface,
      elevation: 1.5,
      shadowColor: AppColors.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.storefront_outlined, color: AppColors.primary, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    branch?.label ?? 'Your branch',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  DateFormat('EEE, d MMM').format(DateTime.now()),
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                figure(counts.todayBookings, 'Booked today', '/bookings'),
                figure(counts.outForDelivery, 'Out for delivery', '/delivery?tab=runs'),
                figure(counts.deliveredToday, 'Delivered today', '/delivery?tab=runs'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Tile grid: three columns on a phone, more on a tablet (a short row fills the width);
/// cell height grows with the phone's font size.
class _Grid extends StatelessWidget {
  const _Grid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return LayoutBuilder(
      builder: (context, c) => GridView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: gridColumns(c.maxWidth, count: children.length, min: 3),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          mainAxisExtent: textScale * 118,
        ),
        children: children,
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Row(
      children: [
        if (color != null) ...[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
}
