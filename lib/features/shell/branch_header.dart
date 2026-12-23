import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/config/env.dart';
import '../../core/format.dart';
import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../auth/application/auth_controller.dart';
import '../masters/data/masters.dart';
import '../wallet/application/wallet_state.dart';

/// Branch wallet (`GET /api/v1/branch-wallet`: the caller's own branch).
class BranchWallet {
  const BranchWallet({required this.available, this.hold, this.currency});

  final num available;
  final num? hold;
  final String? currency;
}

/// Refreshed by pull-to-refresh on Home and after a booking (prepaid bookings debit it).
final branchWalletProvider = FutureProvider<BranchWallet?>((ref) async {
  final userId = ref.watch(sessionProvider.select((s) => s?.userId));
  if (userId == null) return null;
  return ref
      .watch(apiClientProvider)
      .get(
        '/api/v1/branch-wallet',
        parse: (d) {
          final j = jMap(d);
          final available = jNum(j['availableBalance']);
          return available == null
              ? null
              : BranchWallet(available: available, hold: jNum(j['holdBalance']), currency: jStr(j['currency']));
        },
      );
});

/// Top bar on the main screens: a white bar with a gold line. Menu button, company logo and name,
/// branch, wallet balance.
class BranchHeader extends ConsumerWidget implements PreferredSizeWidget {
  const BranchHeader({super.key});

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 6);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final branch = (ref.watch(branchNamesProvider).value ?? const {})[session?.operatingBranchId];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Material(
        color: AppColors.surface,
        shape: AppColors.barLine,
        child: SafeArea(
          bottom: false,
          child: Container(
            height: preferredSize.height,
            padding: const EdgeInsets.only(left: 4, right: 12),
            // The bar's height is fixed, so very large phone text stops growing here.
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Row(
                children: [
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: 'Menu',
                      color: AppColors.primary,
                      icon: const Icon(Icons.menu),
                      onPressed: () => Scaffold.of(context).openDrawer(),
                    ),
                  ),
                  CompanyLogo(name: session?.companyName ?? '', url: session?.companyLogo, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          session?.companyName ?? 'Ambox',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primary),
                        ),
                        Text(
                          branch?.label ?? 'Your branch',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const WalletChip(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wallet balance pill. Hidden when the wallet cannot be read (e.g. a hub user without one).
class WalletChip extends ConsumerWidget {
  const WalletChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wallet = ref.watch(branchWalletProvider);
    return switch (wallet) {
      AsyncData(value: final w?) => Tooltip(
        message: 'Branch wallet: tap to open',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            ref.invalidate(branchWalletProvider);
            if (ref.read(walletAccessProvider).view) context.push('/wallet');
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(20)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.account_balance_wallet_outlined, size: 16, color: AppColors.primary),
                const SizedBox(width: 6),
                Text(
                  Fmt.money(w.available),
                  style: TextStyle(
                    color: w.available < 0 ? AppColors.danger : AppColors.primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      AsyncLoading() => const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

/// Company logo from the session (a URL on the server), or the company's initials.
class CompanyLogo extends ConsumerWidget {
  const CompanyLogo({super.key, required this.name, this.url, this.size = 36});

  final String name;
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final initials = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(size * 0.3)),
      child: Text(
        initials.isEmpty ? 'CS' : initials.toUpperCase(),
        style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w800, fontSize: size * 0.38),
      ),
    );
    final raw = url;
    if (raw == null || raw.isEmpty) return fallback;
    // A path on our own server needs the base URL and the user's token.
    final sameServer = raw.startsWith('/');
    final full = sameServer ? '${Env.apiBaseUrl}$raw' : raw;
    final token = sameServer ? ref.watch(sessionProvider)?.accessToken : null;
    final headers = token == null ? null : {'Authorization': 'Bearer $token'};
    // Logos may be uploaded as SVG (the server accepts PNG/JPEG/SVG/WEBP/ICO);
    // Image.network cannot draw SVG.
    final isSvg = Uri.tryParse(full)?.path.toLowerCase().endsWith('.svg') ?? false;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.3),
      child: Container(
        width: size,
        height: size,
        color: AppColors.surface,
        padding: const EdgeInsets.all(2),
        child: isSvg
            ? SvgPicture.network(
                full,
                fit: BoxFit.contain,
                headers: headers,
                placeholderBuilder: (_) => fallback,
                errorBuilder: (_, _, _) => fallback,
              )
            : Image.network(full, fit: BoxFit.contain, headers: headers, errorBuilder: (_, _, _) => fallback),
      ),
    );
  }
}

/// Section bar for a tab's own title (and tabs) under the branch header.
PreferredSizeWidget sectionBar(String title, {List<Widget>? actions, PreferredSizeWidget? bottom}) => AppBar(
  title: Text(title),
  titleTextStyle: const TextStyle(
    fontFamily: 'Roboto',
    fontSize: 20,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
  ),
  backgroundColor: AppColors.background,
  foregroundColor: AppColors.textPrimary,
  shape: const Border(),
  automaticallyImplyLeading: false,
  toolbarHeight: 48,
  actions: actions,
  bottom: bottom,
);

/// Tab bar for [sectionBar].
TabBar sectionTabs(List<Widget> tabs) => TabBar(
  labelColor: AppColors.primary,
  unselectedLabelColor: AppColors.textSecondary,
  dividerColor: AppColors.border,
  indicatorWeight: 3,
  // Narrow, so "Manifest Receive (In-scan)" fits on half a phone.
  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
  tabs: tabs,
);
