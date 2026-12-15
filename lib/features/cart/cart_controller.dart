import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/account.dart';
import '../shops/shop.dart';
import 'cart.dart';

/// What happened when an item was added.
enum AddResult {
  added,

  /// The cart already has this shop's stock of it, or 99.
  atLimit,

  /// Out of stock: nothing added.
  outOfStock,

  /// The cart holds another shop's items: ask before emptying it.
  otherShop,
}

/// The cart's rules: one shop at a time, never more than the shop has, at
/// most 99 of a thing. Screens call this; it never keeps state of its own.
class CartController {
  CartController(this._repository);

  final CartRepository _repository;

  /// Adds one of [item] from [shopId] to the cart, given its [lines] now.
  Future<AddResult> add({
    required Item item,
    required String shopId,
    required List<CartLine> lines,
  }) async {
    if (!item.inStock) return AddResult.outOfStock;
    if (lines.any((l) => l.shopId != shopId)) return AddResult.otherShop;
    final now = qtyOf(item.id, lines);
    final limit = item.stock < maxQty ? item.stock : maxQty;
    if (now >= limit) return AddResult.atLimit;
    await _repository.setQty(itemId: item.id, shopId: shopId, qty: now + 1);
    return AddResult.added;
  }

  /// Empties the cart, then adds [item]: for "start a new cart from this shop".
  Future<AddResult> replaceWith({
    required Item item,
    required String shopId,
  }) async {
    await _repository.clear();
    return add(item: item, shopId: shopId, lines: const []);
  }

  /// One fewer of an item; the line goes at zero.
  Future<void> removeOne({
    required String itemId,
    required List<CartLine> lines,
  }) async {
    final line = _find(itemId, lines);
    if (line == null) return;
    await _repository.setQty(
      itemId: itemId,
      shopId: line.shopId,
      qty: line.qty - 1,
    );
  }

  /// Takes the item out of the cart.
  Future<void> remove(String itemId) {
    return _repository.setQty(itemId: itemId, shopId: '', qty: 0);
  }

  Future<void> clear() => _repository.clear();

  static int qtyOf(String itemId, List<CartLine> lines) =>
      _find(itemId, lines)?.qty ?? 0;

  static CartLine? _find(String itemId, List<CartLine> lines) {
    for (final l in lines) {
      if (l.itemId == itemId) return l;
    }
    return null;
  }

  /// The cart's total in paise, from the catalogue's prices now. Lines whose
  /// item is gone from the catalogue count for nothing.
  static int totalPaise(List<CartLine> lines, List<Item> catalogue) {
    final prices = {for (final i in catalogue) i.id: i.pricePaise};
    var total = 0;
    for (final l in lines) {
      total += (prices[l.itemId] ?? 0) * l.qty;
    }
    return total;
  }

  static int count(List<CartLine> lines) =>
      lines.fold(0, (sum, l) => sum + l.qty);
}

/// The cart kept while no one is signed in (or without Firebase).
final memoryCartProvider = Provider<MemoryCartRepository>(
  (ref) => MemoryCartRepository(),
);

/// Where the cart is kept: the signed-in shopper's own in Firestore, so it
/// survives a restart and is the same on every device; in memory otherwise.
/// Tests set their own.
final cartRepositoryProvider = Provider<CartRepository>((ref) {
  final db = ref.watch(firestoreProvider);
  final uid = ref.watch(currentUserProvider.select((u) => u.value?.uid));
  if (db != null && uid != null) return FirestoreCartRepository(db, uid);
  return ref.watch(memoryCartProvider);
});

final cartLinesProvider = StreamProvider<List<CartLine>>(
  (ref) => ref.watch(cartRepositoryProvider).lines(),
);

final cartControllerProvider = Provider<CartController>(
  (ref) => CartController(ref.watch(cartRepositoryProvider)),
);
