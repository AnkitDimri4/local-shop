import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../orders/orders.dart';
import '../orders/orders_providers.dart';

/// A shop owner moving an order on, or cancelling it.
abstract interface class OrderActions {
  /// Moves [orderId] to [to]. Throws [OrderActionException] with a message for
  /// the owner when it can't (the functions refuse anything out of order).
  Future<void> move(String orderId, OrderStatus to);
}

class OrderActionException implements Exception {
  const OrderActionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Through the updateOrderStatus Cloud Function, which checks the caller runs
/// the shop and refunds a paid order that's cancelled.
class FirebaseOrderActions implements OrderActions {
  FirebaseOrderActions(this._functions);

  final FirebaseFunctions _functions;

  @override
  Future<void> move(String orderId, OrderStatus to) async {
    try {
      await _functions.httpsCallable('updateOrderStatus').call<Object?>({
        'orderId': orderId,
        'status': to.code,
      });
    } on FirebaseFunctionsException catch (e) {
      throw OrderActionException(
        e.message ?? 'That didn’t work. Please try again.',
      );
    }
  }
}

/// The demo's orders, in memory, with the same moves the functions allow.
class DemoOrderActions implements OrderActions {
  DemoOrderActions(this._orders);

  final MemoryOrdersRepository _orders;

  @override
  Future<void> move(String orderId, OrderStatus to) async {
    final order = _orders.find(orderId);
    if (order == null) throw const OrderActionException('No such order.');
    if (!order.ownerMoves.contains(to)) {
      throw OrderActionException(
        'An order that is ${order.status.label.toLowerCase()} can’t become '
        '${to.label.toLowerCase()}.',
      );
    }
    final refund = to == OrderStatus.cancelled && order.payment == 'paid';
    _orders.put(
      _orders.shopperOf(orderId)!,
      order.copyWith(status: to, payment: refund ? 'refunded' : null),
    );
  }
}

final orderActionsProvider = Provider<OrderActions>((ref) {
  final functions = ref.watch(functionsProvider);
  return functions == null
      ? DemoOrderActions(ref.watch(memoryOrdersProvider))
      : FirebaseOrderActions(functions);
});

/// Every order placed with a shop, newest first, updating live.
final shopOrdersProvider = StreamProvider.family<List<ShopOrder>, String>(
  (ref, shopId) => ref.watch(ordersRepositoryProvider).forShop(shopId),
);

/// What happens when a new order comes in: the computer's alert sound. Tests
/// set their own, to see it happen.
final newOrderAlertProvider = Provider<void Function(ShopOrder)>(
  (ref) =>
      (_) => SystemSound.play(SystemSoundType.alert),
);

/// Two orders for the demo's Doon Bakery, so its owner's dashboard isn't empty
/// without Firebase: one new, one being made.
void seedDemoOrders(MemoryOrdersRepository orders) {
  final now = DateTime.now();
  orders
    ..put(
      'demo-shopper',
      ShopOrder(
        id: 'demo-a7k2q9',
        shopId: 'doon-bakery',
        shopName: 'Doon Bakery',
        lines: const [
          OrderLine(
            itemId: 'doon-13',
            name: 'Rusk, 300 g',
            qty: 2,
            pricePaise: 9000,
          ),
          OrderLine(
            itemId: 'doon-15',
            name: 'Veg puff',
            qty: 3,
            pricePaise: 2500,
          ),
        ],
        totalPaise: 25500,
        status: OrderStatus.placed,
        payment: 'paid',
        createdAt: now.subtract(const Duration(minutes: 4)),
      ),
    )
    ..put(
      'demo-shopper-2',
      ShopOrder(
        id: 'demo-b3m8x1',
        shopId: 'doon-bakery',
        shopName: 'Doon Bakery',
        lines: const [
          OrderLine(
            itemId: 'doon-01',
            name: 'White bread',
            qty: 1,
            pricePaise: 4000,
          ),
        ],
        totalPaise: 4000,
        status: OrderStatus.accepted,
        payment: 'paid',
        createdAt: now.subtract(const Duration(minutes: 18)),
      ),
    );
}
