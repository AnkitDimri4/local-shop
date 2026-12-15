import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

/// One line of the cart: which item, from which shop, how many. No price:
/// prices are read from the catalogue, and checked again on the server.
class CartLine {
  const CartLine({
    required this.itemId,
    required this.shopId,
    required this.qty,
  });

  final String itemId;
  final String shopId;
  final int qty;
}

/// The most of one item in a cart (the security rules allow the same).
const int maxQty = 99;

/// Where the cart is kept.
abstract interface class CartRepository {
  /// The cart's lines, updating live.
  Stream<List<CartLine>> lines();

  /// Sets an item's quantity; 0 removes the line.
  Future<void> setQty({
    required String itemId,
    required String shopId,
    required int qty,
  });

  /// Empties the cart.
  Future<void> clear();
}

/// The signed-in shopper's cart in Firestore, `carts/{uid}/lines/{itemId}`:
/// kept across app restarts and the same on every device they sign in on.
class FirestoreCartRepository implements CartRepository {
  FirestoreCartRepository(this._db, this._uid);

  final FirebaseFirestore _db;
  final String _uid;

  CollectionReference<Map<String, Object?>> get _lines =>
      _db.collection('carts').doc(_uid).collection('lines');

  @override
  Stream<List<CartLine>> lines() {
    return _lines.snapshots().map(
      (snap) => [
        for (final d in snap.docs)
          CartLine(
            itemId: d.id,
            shopId: d.data()['shopId'] as String? ?? '',
            qty: (d.data()['qty'] as num? ?? 0).toInt(),
          ),
      ],
    );
  }

  @override
  Future<void> setQty({
    required String itemId,
    required String shopId,
    required int qty,
  }) {
    if (qty <= 0) return _lines.doc(itemId).delete();
    return _lines.doc(itemId).set({'shopId': shopId, 'qty': qty});
  }

  @override
  Future<void> clear() async {
    final snap = await _lines.get();
    final batch = _db.batch();
    for (final d in snap.docs) {
      batch.delete(d.reference);
    }
    await batch.commit();
  }
}

/// A cart kept in memory, for when no one is signed in yet (sign-in is
/// FIL-149) and for tests. It's gone when the app closes.
class MemoryCartRepository implements CartRepository {
  final Map<String, CartLine> _lines = {};
  final StreamController<List<CartLine>> _changes =
      StreamController.broadcast();

  List<CartLine> get _current => List.unmodifiable(_lines.values);

  /// The lines now, once.
  List<CartLine> get current => _current;

  @override
  Stream<List<CartLine>> lines() {
    return Stream.multi((controller) {
      controller.add(_current);
      final sub = _changes.stream.listen(controller.add);
      controller.onCancel = sub.cancel;
    });
  }

  @override
  Future<void> setQty({
    required String itemId,
    required String shopId,
    required int qty,
  }) async {
    if (qty <= 0) {
      _lines.remove(itemId);
    } else {
      _lines[itemId] = CartLine(itemId: itemId, shopId: shopId, qty: qty);
    }
    _changes.add(_current);
  }

  @override
  Future<void> clear() async {
    _lines.clear();
    _changes.add(_current);
  }
}
