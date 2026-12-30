import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account.dart';
import '../orders/orders_screen.dart';
import '../owner/owner_dashboard.dart';
import '../shops/shops_provider.dart';
import 'push.dart';

/// Around the whole app: keeps this phone's token saved for whoever is signed
/// in, and opens the order a tapped push is about: the shopper's orders, or
/// the owner's dashboard with that order picked.
class PushOpener extends ConsumerStatefulWidget {
  const PushOpener({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<PushOpener> createState() => _PushOpenerState();
}

class _PushOpenerState extends ConsumerState<PushOpener> {
  StreamSubscription<PushTap>? _taps;

  @override
  void initState() {
    super.initState();
    ref.listenManual(currentUserProvider.select((u) => u.value?.uid), (_, uid) {
      if (uid != null) ref.read(pushServiceProvider)?.register(uid);
    }, fireImmediately: true);
    final messaging = ref.read(pushMessagingProvider);
    if (messaging != null) {
      _taps = messaging.taps.listen(_open);
      unawaited(
        messaging.initialTap().then((tap) {
          if (tap != null) _open(tap);
        }),
      );
    }
  }

  @override
  void dispose() {
    _taps?.cancel();
    super.dispose();
  }

  Future<void> _open(PushTap tap) async {
    if (tap.forOwner) {
      final shops = await ref.read(shopsProvider.future);
      final shop = shops.where((s) => s.id == tap.shopId).firstOrNull;
      if (shop == null) return;
      await widget.navigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => OwnerDashboard(shop: shop, openOrderId: tap.orderId),
        ),
      );
    } else {
      await widget.navigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => OrdersScreen(openOrderId: tap.orderId),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
