import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../cart/cart.dart';
import '../shops/shop.dart';
import 'orders.dart';

/// How a checkout ended.
sealed class CheckoutResult {
  const CheckoutResult();
}

/// Paid and placed: the order's id, to show it.
class CheckoutPlaced extends CheckoutResult {
  const CheckoutPlaced(this.orderId);
  final String orderId;
}

/// The shopper closed Razorpay's checkout without paying.
class CheckoutCancelled extends CheckoutResult {
  const CheckoutCancelled();
}

/// Didn't work; [message] says why, in words for the shopper.
class CheckoutFailed extends CheckoutResult {
  const CheckoutFailed(this.message);
  final String message;
}

/// Paying for the cart, and cancelling an order.
abstract interface class CheckoutService {
  Future<CheckoutResult> checkout({required String phone});

  /// Cancels the shopper's order; a paid one is refunded in full.
  Future<void> cancel(String orderId);
}

/// What Razorpay's checkout answered.
sealed class RazorpayOutcome {
  const RazorpayOutcome();
}

class RazorpayPaid extends RazorpayOutcome {
  const RazorpayPaid({required this.paymentId, required this.signature});
  final String paymentId;
  final String signature;
}

class RazorpayClosed extends RazorpayOutcome {
  const RazorpayClosed();
}

class RazorpayError extends RazorpayOutcome {
  const RazorpayError(this.message);
  final String message;
}

/// Opens Razorpay's checkout for one Razorpay order.
abstract interface class RazorpayGateway {
  Future<RazorpayOutcome> pay({
    required String keyId,
    required String razorpayOrderId,
    required int amountPaise,
    required String shopName,
    required String phone,
  });
}

/// Razorpay's own checkout (Android and iOS).
class NativeRazorpayGateway implements RazorpayGateway {
  @override
  Future<RazorpayOutcome> pay({
    required String keyId,
    required String razorpayOrderId,
    required int amountPaise,
    required String shopName,
    required String phone,
  }) {
    final done = Completer<RazorpayOutcome>();
    final razorpay = Razorpay();
    void finish(RazorpayOutcome outcome) {
      if (!done.isCompleted) done.complete(outcome);
      razorpay.clear();
    }

    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) {
      finish(
        RazorpayPaid(
          paymentId: r.paymentId ?? '',
          signature: r.signature ?? '',
        ),
      );
    });
    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
      finish(
        r.code == Razorpay.PAYMENT_CANCELLED
            ? const RazorpayClosed()
            : RazorpayError(r.message ?? 'The payment didn’t go through.'),
      );
    });
    razorpay.open({
      'key': keyId,
      'amount': amountPaise,
      'currency': 'INR',
      'order_id': razorpayOrderId,
      'name': 'Local Shop',
      'description': shopName,
      if (phone.isNotEmpty) 'prefill': {'contact': phone},
    });
    return done.future;
  }
}

/// Calls one Cloud Function with [data] and returns its answer.
typedef CallFunction = Future<Map<String, Object?>> Function(
  String name,
  Map<String, Object?> data,
);

/// Checkout through the Cloud Functions (functions/src/index.js): they price the
/// cart, create the Razorpay order, and mark it paid once the signature checks.
class FirebaseCheckoutService implements CheckoutService {
  FirebaseCheckoutService({required this.call, required this.gateway});

  /// The functions in Mumbai, as the app calls them.
  factory FirebaseCheckoutService.of(FirebaseFunctions functions) {
    return FirebaseCheckoutService(
      call: (name, data) async {
        final result = await functions.httpsCallable(name).call<Object?>(data);
        return (result.data as Map? ?? const {}).cast<String, Object?>();
      },
      gateway: NativeRazorpayGateway(),
    );
  }

  final CallFunction call;
  final RazorpayGateway gateway;

  @override
  Future<CheckoutResult> checkout({required String phone}) async {
    if (kIsWeb) {
      return const CheckoutFailed(
        'Paying works in the Android and iPhone apps.',
      );
    }
    try {
      final order = await call('createOrder', const {});
      final orderId = order['orderId']! as String;
      final outcome = await gateway.pay(
        keyId: order['keyId']! as String,
        razorpayOrderId: order['razorpayOrderId']! as String,
        amountPaise: (order['amountPaise']! as num).toInt(),
        shopName: order['shopName'] as String? ?? '',
        phone: phone,
      );
      switch (outcome) {
        case RazorpayClosed():
          return const CheckoutCancelled();
        case RazorpayError(:final message):
          return CheckoutFailed(message);
        case RazorpayPaid(:final paymentId, :final signature):
          await call('verifyPayment', {
            'orderId': orderId,
            'paymentId': paymentId,
            'signature': signature,
          });
          return CheckoutPlaced(orderId);
      }
    } on FirebaseFunctionsException catch (e) {
      return CheckoutFailed(
        e.message ?? 'Checkout didn’t work. Please try again.',
      );
    }
  }

  @override
  Future<void> cancel(String orderId) async {
    await call('updateOrderStatus', {
      'orderId': orderId,
      'status': 'cancelled',
    });
  }
}

/// Checkout without Firebase (the seed-file build): the order is placed and
/// paid at once, in memory, at the catalogue's prices. Clearly a demo.
class DemoCheckoutService implements CheckoutService {
  DemoCheckoutService({
    required this.uid,
    required this.cart,
    required this.orders,
    required this.shops,
    required this.items,
  });

  final String uid;
  final MemoryCartRepository cart;
  final MemoryOrdersRepository orders;
  final List<Shop> shops;

  /// A shop's catalogue as loaded now.
  final List<Item> Function(String shopId) items;

  static int _next = 0;

  @override
  Future<CheckoutResult> checkout({required String phone}) async {
    final lines = cart.current;
    if (lines.isEmpty) return const CheckoutFailed('Your cart is empty.');
    final shopId = lines.first.shopId;
    final catalogue = {for (final i in items(shopId)) i.id: i};
    final placed = <OrderLine>[];
    for (final l in lines) {
      final item = catalogue[l.itemId];
      if (item == null) {
        return const CheckoutFailed(
          'Something in your cart is no longer sold. Remove it and try again.',
        );
      }
      placed.add(
        OrderLine(
          itemId: l.itemId,
          name: item.name,
          qty: l.qty,
          pricePaise: item.pricePaise,
        ),
      );
    }
    final id = 'demo-${++_next}';
    orders.put(
      uid,
      ShopOrder(
        id: id,
        shopId: shopId,
        shopName: shops.where((s) => s.id == shopId).firstOrNull?.name ?? '',
        lines: placed,
        totalPaise: placed.fold(0, (sum, l) => sum + l.pricePaise * l.qty),
        status: OrderStatus.placed,
        payment: 'paid',
        createdAt: DateTime.now(),
      ),
    );
    await cart.clear();
    return CheckoutPlaced(id);
  }

  @override
  Future<void> cancel(String orderId) async {
    final order = orders.find(orderId);
    if (order == null || !order.shopperCanCancel) return;
    orders.put(
      uid,
      order.copyWith(
        status: OrderStatus.cancelled,
        payment: order.payment == 'paid' ? 'refunded' : order.payment,
      ),
    );
  }
}
