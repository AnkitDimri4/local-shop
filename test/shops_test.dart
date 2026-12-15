import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/features/shops/shop.dart';
import 'package:local_shop/features/shops/shop_repository.dart';

void main() {
  final seedJson = File('assets/seed/shops.json').readAsStringSync();

  group('the seed file', () {
    final repo = SeedShopRepository.fromJson(seedJson);

    test('has three Dehradun shops, by name, with 20 items each', () async {
      final shops = await repo.shops().first;
      expect(shops.map((s) => s.name), [
        'Doon Bakery',
        'Ganga Medical Hall',
        'Sharma General Store',
      ]);
      for (final shop in shops) {
        expect(
          await repo.items(shop.id).first,
          hasLength(20),
          reason: shop.name,
        );
      }
    });

    test(
      'every price is whole paise above zero, and no stock is negative',
      () async {
        for (final shop in await repo.shops().first) {
          for (final item in await repo.items(shop.id).first) {
            expect(item.pricePaise, greaterThan(0), reason: item.name);
            expect(item.stock, greaterThanOrEqualTo(0), reason: item.name);
          }
        }
      },
    );

    test('a catalogue comes by category, then name', () async {
      final items = await repo.items('doon-bakery').first;
      final categories = items.map((i) => i.category).toList();
      expect(categories, [...categories]..sort());
      expect(items.first.category, 'Biscuits');
    });

    test('some items are out of stock, so the app shows that case', () async {
      final out = <Item>[];
      for (final shop in await repo.shops().first) {
        out.addAll((await repo.items(shop.id).first).where((i) => !i.inStock));
      }
      expect(out, isNotEmpty);
    });
  });

  test('a search matches a shop’s name, area or kind, ignoring case', () {
    const shop = Shop(
      id: 'doon',
      name: 'Doon Bakery',
      area: 'Paltan Bazaar',
      kind: 'Bakery',
    );
    expect(shop.matches(''), isTrue);
    expect(shop.matches('doon'), isTrue);
    expect(shop.matches('paltan'), isTrue);
    expect(shop.matches('BAKERY'), isTrue);
    expect(shop.matches('pharmacy'), isFalse);
  });

  group('in Firestore', () {
    test('reads shops by name and a catalogue from its items', () async {
      final db = FakeFirebaseFirestore();
      await db.doc('shops/b').set({
        'name': 'Zebra Store',
        'area': 'Rajpur Road',
      });
      await db.doc('shops/a').set({
        'name': 'Apple Store',
        'area': 'Clock Tower',
        'open': false,
      });
      await db.doc('shops/a/items/2').set({
        'name': 'Tea',
        'category': 'Drinks',
        'pricePaise': 12000,
        'stock': 4,
      });
      await db.doc('shops/a/items/1').set({
        'name': 'Biscuits',
        'category': 'Bakery',
        'pricePaise': 3000,
        'stock': 0,
      });

      final repo = FirestoreShopRepository(db);
      final shops = await repo.shops().first;
      expect(shops.map((s) => s.name), ['Apple Store', 'Zebra Store']);
      expect(shops.first.open, isFalse);

      final items = await repo.items('a').first;
      expect(items.map((i) => i.name), ['Biscuits', 'Tea']);
      expect(items.first.inStock, isFalse);
      expect(items.last.pricePaise, 12000);
    });
  });
}
