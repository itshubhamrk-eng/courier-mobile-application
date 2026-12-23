import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';
import 'ui.dart';

/// One of a home screen's main jobs, with a second line for its pending count.
class MainAction {
  const MainAction(this.label, this.note, this.icon, this.color, this.onTap, {this.filled = false});

  final String label;
  final String note;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  /// Solid colour: the one job done most often.
  final bool filled;
}

/// The big buttons: two a row on a phone, all in one row on a tablet. With an odd
/// number the first one takes a full row, so no gap is left.
class MainActions extends StatelessWidget {
  const MainActions({super.key, required this.actions});

  final List<MainAction> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final rows = <List<MainAction>>[];
      if (c.maxWidth >= 600) {
        rows.add(actions);
      } else {
        final odd = actions.length % 2;
        if (odd == 1) rows.add([actions.first]);
        for (var i = odd; i < actions.length; i += 2) {
          rows.add(actions.sublist(i, i + 2));
        }
      }
      return Column(
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (j, a) in row.indexed) ...[
                    if (j > 0) const SizedBox(width: 10),
                    Expanded(child: _MainTile(action: a)),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _MainTile extends StatelessWidget {
  _MainTile({required this.action}) : super(key: ValueKey('big-${action.label}'));

  final MainAction action;

  @override
  Widget build(BuildContext context) {
    final a = action;
    return Material(
      color: a.filled ? a.color : AppColors.surface,
      elevation: 1.5,
      shadowColor: AppColors.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: a.filled ? a.color : AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: a.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 124),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: a.filled ? Colors.white.withValues(alpha: 0.35) : a.color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(a.icon, size: 26, color: a.filled ? AppColors.onAccent : a.color),
                ),
                const SizedBox(height: 10),
                Text(
                  a.label,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: a.filled ? AppColors.onAccent : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  a.note,
                  style: TextStyle(fontSize: 12, color: a.filled ? AppColors.onAccent : AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The less used actions: small icons in one card, three a row on a phone.
class MoreActions extends StatelessWidget {
  const MoreActions({super.key, required this.actions});

  final List<MoreAction> actions;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface,
    elevation: 1.5,
    shadowColor: AppColors.shadow,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: AppColors.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: LayoutBuilder(
        builder: (context, c) {
          final columns = gridColumns(c.maxWidth, count: actions.length, minTileWidth: 110, min: 3);
          return Wrap(
            children: [
              for (final a in actions)
                SizedBox(
                  width: (c.maxWidth / columns).floorToDouble(),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => context.push(a.route),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                      child: Column(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: a.color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(a.icon, color: a.color, size: 21),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            a.label,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class MoreAction {
  const MoreAction(this.label, this.icon, this.route, this.color);

  final String label;
  final IconData icon;
  final String route;
  final Color color;
}
