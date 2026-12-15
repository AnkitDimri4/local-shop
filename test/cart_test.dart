import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/features/cart/cart.dart';
import 'package:local_shop/features/cart/cart_controller.dart';
import 'package:local_shop/features/shops/shop.dart';

const bread = Item(
  id: 'bread',
  name: 'White bread',
  category: 'Breads',
  pricePaise: 4000,
  stock: 3,
);
const puff = Item(
  id: 'puff',
  name: 'Veg puff',
  category: 'Savoury',
  pricePaise: 2500,
  stock: 200,
);
const samosa = Item(
  id: 'samosa',
  name: 'Bun samosa',
  category: 'Savoury',
  pricePaise: 3000,
  stock: 0,
);

void main() {
  late MemoryCartRepository repo;
  late CartController cart;

  Future<List<CartLine>> lines() => repo.lines().first;
  Future<AddResult> add(Item item, {String shopId = 'doon'}) async =>
      cart.add(item: item, shopId: shopId, lines: await lines());

  setUp(() {
    repo = MemoryCartRepository();
    cart = CartController(repo);
  });

  test('adding the same item again adds one more', () async {
    expect(await add(bread), AddResult.added);
    expect(await add(bread), AddResult.added);
    final now = await lines();
    expect(now.single.qty, 2);
    expect(now.single.shopId, 'doon');
  });

  test('never more than the shop has, and never more than 99', () async {
    for (var i = 0; i < 3; i++) {
      await add(bread);
    }
    expect(await add(bread), AddResult.atLimit);
    expect(CartController.qtyOf('bread', await lines()), 3);

    for (var i = 0; i < 99; i++) {
      await add(puff);
    }
    expect(await add(puff), AddResult.atLimit);
    expect(CartController.qtyOf('puff', await lines()), maxQty);
  });

  test('an out-of-stock item is never added', () async {
    expect(await add(samosa), AddResult.outOfStock);
    expect(await lines(), isEmpty);
  });

  test(
    'one shop at a time: another shop asks first, then starts afresh',
    () async {
      await add(bread);
      expect(await add(puff, shopId: 'sharma'), AddResult.otherShop);
      expect((await lines()).single.itemId, 'bread');

      await cart.replaceWith(item: puff, shopId: 'sharma');
      final now = await lines();
      expect(now.single.itemId, 'puff');
      expect(now.single.shopId, 'sharma');
    },
  );

  test('one fewer goes down by one, and the line goes at zero', () async {
    await add(bread);
    await add(bread);
    await cart.removeOne(itemId: 'bread', lines: await lines());
    expect(CartController.qtyOf('bread', await lines()), 1);
    await cart.removeOne(itemId: 'bread', lines: await lines());
    expect(await lines(), isEmpty);
  });

  test(
    'the total uses the catalogue’s prices now, never a stored price',
    () async {
      await add(bread);
      await add(bread);
      await add(puff);
      final now = await lines();
      expect(CartController.totalPaise(now, const [bread, puff]), 10500);
      expect(CartController.count(now), 3);

      const dearer = Item(
        id: 'bread',
        name: 'White bread',
        category: 'Breads',
        pricePaise: 4500,
        stock: 3,
      );
      expect(CartController.totalPaise(now, const [dearer, puff]), 11500);
      // An item gone from the catalogue counts for nothing
      expect(CartController.totalPaise(now, const [puff]), 2500);
    },
  );

  group('in Firestore', () {
    late FakeFirebaseFirestore db;
    late FirestoreCartRepository firestore;

    setUp(() {
      db = FakeFirebaseFirestore();
      firestore = FirestoreCartRepository(db, 'shopper-1');
    });

    test('keeps lines at carts/{uid}/lines/{itemId}, with no price', () async {
      await firestore.setQty(itemId: 'bread', shopId: 'doon', qty: 2);
      final doc = await db.doc('carts/shopper-1/lines/bread').get();
      expect(doc.data(), {'shopId': 'doon', 'qty': 2});

      final read = await firestore.lines().first;
      expect(read.single.qty, 2);
    });

    test(
      'a quantity of zero deletes the line; clear empties the cart',
      () async {
        await firestore.setQty(itemId: 'bread', shopId: 'doon', qty: 2);
        await firestore.setQty(itemId: 'puff', shopId: 'doon', qty: 1);
        await firestore.setQty(itemId: 'bread', shopId: 'doon', qty: 0);
        expect(
          (await db.doc('carts/shopper-1/lines/bread').get()).exists,
          isFalse,
        );

        await firestore.clear();
        expect(
          (await db.collection('carts/shopper-1/lines').get()).docs,
          isEmpty,
        );
      },
    );
  });
}
