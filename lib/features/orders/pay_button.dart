import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account.dart';
import '../auth/account_screen.dart';
import '../experiment/experiment.dart';
import '../push/push.dart';
import 'checkout.dart';
import 'orders_providers.dart';
import 'orders_screen.dart';

/// The cart's "Pay ₹…" button: asks a signed-out shopper to sign in first,
/// then runs the checkout and opens their orders once it's placed.
class PayButton extends ConsumerStatefulWidget {
  const PayButton({super.key, required this.totalPaise, required this.shopId});

  final int totalPaise;

  /// For the checkout's events: which shop the cart is from.
  final String shopId;

  @override
  ConsumerState<PayButton> createState() => _PayButtonState();
}

class _PayButtonState extends ConsumerState<PayButton> {
  bool _paying = false;

  @override
  void initState() {
    super.initState();
    // The cart opened with something to pay for: the A/B test's first step
    if (widget.totalPaise > 0) {
      unawaited(
        ref
            .read(analyticsProvider)
            .checkoutOpened(
              shopId: widget.shopId,
              totalPaise: widget.totalPaise,
            ),
      );
    }
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pay() async {
    final checkout = ref.read(checkoutServiceProvider);
    if (checkout == null) {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const AccountScreen()));
      return;
    }
    final phone =
        ref.read(profileProvider).value?.phone ??
        ref.read(currentUserProvider).value?.phone ??
        '';
    setState(() => _paying = true);
    final analytics = ref.read(analyticsProvider);
    final total = widget.totalPaise;
    unawaited(
      analytics.paymentStarted(shopId: widget.shopId, totalPaise: total),
    );
    final result = await checkout.checkout(phone: phone);
    if (result is CheckoutPlaced) {
      unawaited(
        analytics.paymentDone(
          shopId: widget.shopId,
          orderId: result.orderId,
          totalPaise: total,
        ),
      );
    }
    if (!mounted) return;
    setState(() => _paying = false);
    switch (result) {
      case CheckoutPlaced():
        // After their first order is when hearing of it makes sense: ask then
        final uid = ref.read(currentUserProvider).value?.uid;
        final push = ref.read(pushServiceProvider);
        if (uid != null && push != null) unawaited(push.ask(uid));
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const OrdersScreen()),
        );
      case CheckoutCancelled():
        _say('Payment cancelled. Your cart is still here.');
      case CheckoutFailed(:final message):
        _say(message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(checkoutServiceProvider) != null;
    final label = !signedIn
        ? 'Sign in to pay'
        : _paying
        ? 'Paying…'
        : ref
              .watch(experimentsProvider)
              .checkoutButton
              .label(widget.totalPaise);
    return FilledButton(
      onPressed: _paying || widget.totalPaise <= 0 ? null : _pay,
      child: Text(label),
    );
  }
}
