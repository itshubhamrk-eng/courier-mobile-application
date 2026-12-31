import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../../auth/data/session.dart';
import 'masters.dart';

/// TBB (To Be Billed): the customer is invoiced later. Same rule as the server.
bool isTbbMode(Option m) => m.flags['requiresCreditAccount'] == true || m.code.toUpperCase() == 'TBB';

/// Owner's rule: only Company Admin (and the platform's own admins) sees what a TBB customer is charged.
bool seesTbbAmounts(Session? s) =>
    s != null && s.roles.any(const {'COMPANY_ADMIN', 'SUPER_ADMIN', 'PLATFORM_ADMIN'}.contains);

/// Whether amounts booked under a payment mode id must stay hidden from this user. Until the payment
/// modes are loaded nobody can tell, so they stay hidden then too.
final tbbHiddenProvider = Provider<bool Function(String? modeId)>((ref) {
  if (seesTbbAmounts(ref.watch(sessionProvider))) return (_) => false;
  final modes = ref.watch(paymentModesProvider).value;
  if (modes == null) return (id) => id != null;
  final tbb = {
    for (final m in modes)
      if (isTbbMode(m)) m.id,
  };
  return tbb.contains;
});
