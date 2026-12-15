import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

/// One line of a placed order, at the price it was sold for.
class OrderLine {
  const OrderLine({
    required this.itemId,
    required this.name,
    required this.qty,
    required this.pricePaise,
  });

  factory OrderLine.fromMap(Map<String, Object?> data) => OrderLine(
    itemId: data['itemId'] as String? ?? '',
    name: data['name'] as String? ?? '',
    qty: (data['qty'] as num? ?? 0).toInt(),
    pricePaise: (data['pricePaise'] as num? ?? 0).toInt(),
  );

  final String itemId;
  final String name;
  final int qty;
  final int pricePaise;
}

/// Where an order is: the Cloud Functions (functions/src/orders.js) move it.
enum OrderStatus {
  awaitingPayment('awaiting_payment', 'Waiting for payment'),
  placed('placed', 'Placed'),
  accepted('accepted', 'Accepted by the shop'),
  ready('ready', 'Ready to collect'),
  collected('collected', 'Collected'),
  cancelled('cancelled', 'Cancelled');

  const OrderStatus(this.code, this.label);

  final String code;
  final String label;

  static OrderStatus from(String? code) => values.firstWhere(
    (s) => s.code == code,
    orElse: () => OrderStatus.awaitingPayment,
  );
}

/// An order from one shop. Written only by the Cloud Functions.
class ShopOrder {
  const ShopOrder({
    required this.id,
    required this.shopId,
    required this.shopName,
    required this.lines,
    required this.totalPaise,
    required this.status,
    this.payment = 'pending',
    this.createdAt,
  });

  factory ShopOrder.fromMap(String id, Map<String, Object?> data) => ShopOrder(
    id: id,
    shopId: data['shopId'] as String? ?? '',
    shopName: data['shopName'] as String? ?? '',
    lines: [
      for (final l in (data['lines'] as List<Object?>? ?? const []))
        OrderLine.fromMap((l! as Map).cast<String, Object?>()),
    ],
    totalPaise: (data['totalPaise'] as num? ?? 0).toInt(),
    status: OrderStatus.from(data['status'] as String?),
    payment: data['payment'] as String? ?? 'pending',
    createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
  );

  final String id;
  final String shopId;
  final String shopName;
  final List<OrderLine> lines;
  final int totalPaise;
  final OrderStatus status;

  /// pending, paid, refunded or refund_failed.
  final String payment;
  final DateTime? createdAt;

  /// The shopper can cancel until the shop accepts it (the functions agree).
  bool get shopperCanCancel =>
      status == OrderStatus.awaitingPayment || status == OrderStatus.placed;

  ShopOrder copyWith({OrderStatus? status, String? payment}) => ShopOrder(
    id: id,
    shopId: shopId,
    shopName: shopName,
    lines: lines,
    totalPaise: totalPaise,
    status: status ?? this.status,
    payment: payment ?? this.payment,
    createdAt: createdAt,
  );
}

/// The orders a shopper can see: their own, newest first.
abstract interface class OrdersRepository {
  Stream<List<ShopOrder>> mine(String uid);
}

List<ShopOrder> _newestFirst(Iterable<ShopOrder> orders) {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  return orders.toList()
    ..sort((a, b) => (b.createdAt ?? epoch).compareTo(a.createdAt ?? epoch));
}

class FirestoreOrdersRepository implements OrdersRepository {
  FirestoreOrdersRepository(this._db);

  final FirebaseFirestore _db;

  // Sorted here rather than by Firestore, so no composite index is needed
  @override
  Stream<List<ShopOrder>> mine(String uid) => _db
      .collection('orders')
      .where('shopperUid', isEqualTo: uid)
      .snapshots()
      .map(
        (snap) => _newestFirst([
          for (final d in snap.docs) ShopOrder.fromMap(d.id, d.data()),
        ]),
      );
}

/// Orders kept in memory: for the demo build (no Firebase) and tests.
class MemoryOrdersRepository implements OrdersRepository {
  final Map<String, (String, ShopOrder)> _orders = {};
  final StreamController<void> _changes = StreamController.broadcast();

  List<ShopOrder> _of(String uid) => _newestFirst([
    for (final (owner, order) in _orders.values)
      if (owner == uid) order,
  ]);

  @override
  Stream<List<ShopOrder>> mine(String uid) {
    return Stream.multi((controller) {
      controller.add(_of(uid));
      final sub = _changes.stream.listen((_) => controller.add(_of(uid)));
      controller.onCancel = sub.cancel;
    });
  }

  void put(String uid, ShopOrder order) {
    _orders[order.id] = (uid, order);
    _changes.add(null);
  }

  ShopOrder? find(String id) => _orders[id]?.$2;
}
