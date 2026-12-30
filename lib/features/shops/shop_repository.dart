import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'shop.dart';

/// Where shops and their catalogues come from: Firestore, or the seed file
/// while the app runs without Firebase.
abstract interface class ShopRepository {
  /// The shops, by name, updating live.
  Stream<List<Shop>> shops();

  /// A shop's catalogue, by category then name, updating live.
  Stream<List<Item>> items(String shopId);

  /// Adds or changes one of a shop's items. The rules let only its owner.
  Future<void> saveItem(String shopId, Item item);
}

List<Item> _sorted(Iterable<Item> items) {
  return items.toList()..sort((a, b) {
    final byCategory = a.category.compareTo(b.category);
    return byCategory != 0 ? byCategory : a.name.compareTo(b.name);
  });
}

/// Shops and catalogues in Firestore: `shops/{id}` and `shops/{id}/items/{id}`.
class FirestoreShopRepository implements ShopRepository {
  FirestoreShopRepository(this._db);

  final FirebaseFirestore _db;

  @override
  Stream<List<Shop>> shops() {
    return _db
        .collection('shops')
        .orderBy('name')
        .snapshots()
        .map(
          (snap) => [for (final d in snap.docs) Shop.fromMap(d.id, d.data())],
        );
  }

  @override
  Stream<List<Item>> items(String shopId) {
    return _db
        .collection('shops')
        .doc(shopId)
        .collection('items')
        .snapshots()
        .map(
          (snap) => _sorted([
            for (final d in snap.docs) Item.fromMap(d.id, d.data()),
          ]),
        );
  }

  @override
  Future<void> saveItem(String shopId, Item item) => _db
      .collection('shops')
      .doc(shopId)
      .collection('items')
      .doc(item.id)
      .set(item.toMap());
}

/// The seed file's shops (assets/seed/shops.json), kept in memory: the app runs
/// with these until Firebase is set up, and tests use them too.
class SeedShopRepository implements ShopRepository {
  SeedShopRepository(this._shops, this._items);

  /// From the seed file's JSON text.
  factory SeedShopRepository.fromJson(String json) {
    final data = jsonDecode(json) as Map<String, Object?>;
    final shops = <Shop>[];
    final items = <String, List<Item>>{};
    for (final raw in (data['shops'] as List<Object?>? ?? const [])) {
      final shop = raw! as Map<String, Object?>;
      final id = shop['id']! as String;
      shops.add(Shop.fromMap(id, shop));
      items[id] = [
        for (final rawItem in (shop['items'] as List<Object?>? ?? const []))
          Item.fromMap(
            (rawItem! as Map<String, Object?>)['id']! as String,
            rawItem as Map<String, Object?>,
          ),
      ];
    }
    shops.sort((a, b) => a.name.compareTo(b.name));
    return SeedShopRepository(shops, items);
  }

  final List<Shop> _shops;
  final Map<String, List<Item>> _items;

  /// An item as it is now, without waiting on a stream.
  Item? itemNow(String shopId, String itemId) {
    for (final item in _items[shopId] ?? const <Item>[]) {
      if (item.id == itemId) return item;
    }
    return null;
  }

  final StreamController<String> _changes = StreamController.broadcast();

  @override
  Stream<List<Shop>> shops() => Stream.value(List.unmodifiable(_shops));

  @override
  Stream<List<Item>> items(String shopId) {
    List<Item> now() => _sorted(_items[shopId] ?? const []);
    return Stream.multi((controller) {
      controller.add(now());
      final sub = _changes.stream
          .where((changed) => changed == shopId)
          .listen((_) => controller.add(now()));
      controller.onCancel = sub.cancel;
    });
  }

  /// Changes the demo's catalogue in memory, so the demo owner's edits show.
  @override
  Future<void> saveItem(String shopId, Item item) async {
    final list = _items.putIfAbsent(shopId, () => []);
    final at = list.indexWhere((i) => i.id == item.id);
    if (at < 0) {
      list.add(item);
    } else {
      list[at] = item;
    }
    _changes.add(shopId);
  }
}
