import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/features/auth/account.dart';
import 'package:local_shop/features/auth/auth.dart';
import 'package:local_shop/features/orders/orders.dart';
import 'package:local_shop/features/orders/orders_providers.dart';
import 'package:local_shop/features/owner/owner.dart';
import 'package:local_shop/features/owner/owner_dashboard.dart';
import 'package:local_shop/features/shops/shop.dart';
import 'package:local_shop/features/shops/shop_repository.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

SeedShopRepository freshSeed() => SeedShopRepository.fromJson(
  File('assets/seed/shops.json').readAsStringSync(),
);

const doon = Shop(
  id: 'doon-bakery',
  name: 'Doon Bakery',
  area: 'Rajpur Road',
  ownerUid: 'owner-doon-bakery',
);

ShopOrder newOrder(String id) => ShopOrder(
  id: id,
  shopId: 'doon-bakery',
  shopName: 'Doon Bakery',
  lines: const [
    OrderLine(itemId: 'doon-01', name: 'White bread', qty: 2, pricePaise: 4000),
  ],
  totalPaise: 8000,
  status: OrderStatus.placed,
  payment: 'paid',
  createdAt: DateTime(2026, 12, 30, 9, 15),
);

class Setup {
  Setup(this.orders, this.seed, this.alerts);

  final MemoryOrdersRepository orders;
  final SeedShopRepository seed;
  final List<ShopOrder> alerts;
}

/// The dashboard on a laptop-sized window, with the two demo orders.
Future<Setup> openDashboard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(2400, 1600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final orders = MemoryOrdersRepository();
  seedDemoOrders(orders);
  final seed = freshSeed();
  final alerts = <ShopOrder>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        shopRepositoryProvider.overrideWithValue(seed),
        memoryOrdersProvider.overrideWithValue(orders),
        newOrderAlertProvider.overrideWithValue(alerts.add),
      ],
      child: const MaterialApp(home: OwnerDashboard(shop: doon)),
    ),
  );
  await tester.pumpAndSettle();
  return Setup(orders, seed, alerts);
}

void main() {
  group('the owner’s moves', () {
    test('follow the order’s stage', () {
      ShopOrder at(OrderStatus s) => newOrder('x').copyWith(status: s);
      expect(at(OrderStatus.placed).ownerMoves, [
        OrderStatus.accepted,
        OrderStatus.cancelled,
      ]);
      expect(at(OrderStatus.accepted).ownerMoves, [
        OrderStatus.ready,
        OrderStatus.cancelled,
      ]);
      expect(at(OrderStatus.ready).ownerMoves, [OrderStatus.collected]);
      expect(at(OrderStatus.collected).ownerMoves, isEmpty);
      expect(at(OrderStatus.cancelled).ownerMoves, isEmpty);
      expect(at(OrderStatus.awaitingPayment).ownerMoves, isEmpty);
    });

    test('the demo refunds a paid order it cancels', () async {
      final orders = MemoryOrdersRepository();
      seedDemoOrders(orders);
      final actions = DemoOrderActions(orders);
      await actions.move('demo-a7k2q9', OrderStatus.cancelled);
      expect(orders.find('demo-a7k2q9')!.status, OrderStatus.cancelled);
      expect(orders.find('demo-a7k2q9')!.payment, 'refunded');
      expect(orders.shopperOf('demo-a7k2q9'), 'demo-shopper');
    });

    test('the demo refuses a move the stage doesn’t allow', () async {
      final orders = MemoryOrdersRepository();
      seedDemoOrders(orders);
      final actions = DemoOrderActions(orders);
      await expectLater(
        actions.move('demo-a7k2q9', OrderStatus.collected),
        throwsA(isA<OrderActionException>()),
      );
      expect(orders.find('demo-a7k2q9')!.status, OrderStatus.placed);
    });

    test('a shop sees only its own orders', () async {
      final orders = MemoryOrdersRepository();
      seedDemoOrders(orders);
      orders.put(
        'someone',
        const ShopOrder(
          id: 'elsewhere',
          shopId: 'sharma-general-store',
          shopName: 'Sharma General Store',
          lines: [],
          totalPaise: 0,
          status: OrderStatus.placed,
        ),
      );
      final ids = (await orders.forShop('doon-bakery').first).map((o) => o.id);
      expect(ids, ['demo-a7k2q9', 'demo-b3m8x1']);
    });
  });

  test('a saved item shows straight away in the catalogue', () async {
    final seed = freshSeed();
    final bread = (await seed.items('doon-bakery').first).first;
    final updates = seed.items('doon-bakery').skip(1).first;
    await seed.saveItem(
      'doon-bakery',
      bread.copyWith(pricePaise: 4500, stock: 0),
    );
    final saved = (await updates).first;
    expect(saved.pricePaise, 4500);
    expect(saved.inStock, isFalse);
  });

  group('the dashboard', () {
    testWidgets('shows new and in-progress orders side by side with the '
        'catalogue', (tester) async {
      await openDashboard(tester);
      expect(find.text('New (1)'), findsOneWidget);
      expect(find.text('Being made (1)'), findsOneWidget);
      expect(find.text('#A7K2Q9'), findsOneWidget);
      expect(find.text('2 × Rusk, 300 g'), findsOneWidget);
      expect(find.text('₹255 · paid'), findsOneWidget);
      // The catalogue is on screen too, not behind a tab
      expect(find.text('Breads'), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
    });

    testWidgets('takes an order from new to collected', (tester) async {
      final s = await openDashboard(tester);
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(s.orders.find('demo-a7k2q9')!.status, OrderStatus.accepted);
      expect(find.text('Being made (2)'), findsOneWidget);

      await tester.tap(find.text('Mark ready').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collected'));
      await tester.pumpAndSettle();
      final done = [
        s.orders.find('demo-a7k2q9')!.status,
        s.orders.find('demo-b3m8x1')!.status,
      ];
      expect(done, contains(OrderStatus.collected));
      expect(find.text('Finished'), findsOneWidget);
    });

    testWidgets('cancelling asks first, then refunds', (tester) async {
      final s = await openDashboard(tester);
      await tester.tap(find.text('Cancel').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('gets back the ₹255'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(s.orders.find('demo-a7k2q9')!.status, OrderStatus.placed);

      await tester.tap(find.text('Cancel').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel order'));
      await tester.pumpAndSettle();
      expect(s.orders.find('demo-a7k2q9')!.status, OrderStatus.cancelled);
      expect(s.orders.find('demo-a7k2q9')!.payment, 'refunded');
      expect(find.textContaining('refunded'), findsOneWidget);
    });

    testWidgets('A on the keyboard accepts the new order', (tester) async {
      final s = await openDashboard(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pumpAndSettle();
      expect(s.orders.find('demo-a7k2q9')!.status, OrderStatus.accepted);
    });

    testWidgets('R marks the selected order ready', (tester) async {
      final s = await openDashboard(tester);
      await tester.tap(find.text('1 × White bread'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(s.orders.find('demo-b3m8x1')!.status, OrderStatus.ready);
      expect(s.orders.find('demo-a7k2q9')!.status, OrderStatus.placed);
    });

    testWidgets('a new order plays the alert and says so', (tester) async {
      final s = await openDashboard(tester);
      expect(s.alerts, isEmpty);
      s.orders.put('shopper-3', newOrder('order-zz91pq'));
      await tester.pumpAndSettle();
      expect(s.alerts.map((o) => o.id), ['order-zz91pq']);
      expect(find.text('New order #ZZ91PQ: ₹80'), findsOneWidget);
      expect(find.text('New (2)'), findsOneWidget);
    });

    testWidgets('changes an item’s price and stock', (tester) async {
      final s = await openDashboard(tester);
      await tester.tap(find.byTooltip('Change White bread'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Price'), '45.50');
      await tester.enterText(find.widgetWithText(TextField, 'In stock'), '0');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final bread = s.seed.itemNow('doon-bakery', 'doon-01')!;
      expect(bread.pricePaise, 4550);
      expect(bread.stock, 0);
      expect(find.text('₹45.50'), findsOneWidget);
    });

    testWidgets('won’t save a price that isn’t one', (tester) async {
      final s = await openDashboard(tester);
      await tester.tap(find.byTooltip('Change White bread'));
      await tester.pumpAndSettle();
      for (final bad in ['', 'forty', '0', '40.505', '200000']) {
        await tester.enterText(find.widgetWithText(TextField, 'Price'), bad);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(
          find.text('Enter a price in rupees, like 40 or 40.50.'),
          findsOneWidget,
          reason: bad,
        );
      }
      expect(s.seed.itemNow('doon-bakery', 'doon-01')!.pricePaise, 4000);
    });

    testWidgets('on a narrow window, orders and catalogue are tabs', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final orders = MemoryOrdersRepository();
      seedDemoOrders(orders);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shopRepositoryProvider.overrideWithValue(freshSeed()),
            memoryOrdersProvider.overrideWithValue(orders),
          ],
          child: const MaterialApp(home: OwnerDashboard(shop: doon)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TabBar), findsOneWidget);
      await tester.tap(find.text('Catalogue'));
      await tester.pumpAndSettle();
      expect(find.text('Breads'), findsOneWidget);
    });
  });

  group('on a computer', () {
    Future<DemoAuthRepository> openDesktop(
      WidgetTester tester, {
      AppUser? signedIn,
    }) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(2400, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final auth = DemoAuthRepository(signedIn: signedIn);
      final orders = MemoryOrdersRepository();
      seedDemoOrders(orders);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shopRepositoryProvider.overrideWithValue(freshSeed()),
            authRepositoryProvider.overrideWithValue(auth),
            memoryOrdersProvider.overrideWithValue(orders),
          ],
          child: const LocalShopApp(themeMode: ThemeMode.light),
        ),
      );
      await tester.pumpAndSettle();
      return auth;
    }

    testWidgets('the demo owner signs in and sees their shop', (tester) async {
      await openDesktop(tester);
      expect(find.text('Local Shop for shop owners'), findsOneWidget);
      await tester.tap(find.text('Sign in as Doon Bakery’s owner (demo)'));
      await tester.pumpAndSettle();
      expect(find.byType(OwnerDashboard), findsOneWidget);
      expect(find.text('New (1)'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('someone who runs no shop is told so', (tester) async {
      await openDesktop(
        tester,
        signedIn: const AppUser(uid: 'demo-google', name: 'Demo shopper'),
      );
      expect(find.text('This account doesn’t run a shop yet.'), findsOneWidget);
      await tester.tap(find.text('Browse shops'));
      await tester.pumpAndSettle();
      expect(find.text('Doon Bakery'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('on a phone, an owner reaches the dashboard from the home '
      'screen', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shopRepositoryProvider.overrideWithValue(freshSeed()),
          authRepositoryProvider.overrideWithValue(
            DemoAuthRepository(
              signedIn: const AppUser(uid: 'owner-doon-bakery'),
            ),
          ),
        ],
        child: const LocalShopApp(themeMode: ThemeMode.light),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Your shop'));
    await tester.pumpAndSettle();
    expect(find.byType(OwnerDashboard), findsOneWidget);
  });
}
