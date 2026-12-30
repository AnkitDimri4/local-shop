import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/features/auth/account.dart';
import 'package:local_shop/features/auth/auth.dart';
import 'package:local_shop/features/orders/orders.dart';
import 'package:local_shop/features/orders/orders_providers.dart';
import 'package:local_shop/features/orders/orders_screen.dart';
import 'package:local_shop/features/owner/owner.dart';
import 'package:local_shop/features/owner/owner_dashboard.dart';
import 'package:local_shop/features/push/push.dart';
import 'package:local_shop/features/shops/shop_repository.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

/// Cloud Messaging, standing in: a permission to grant or refuse, an ID, and
/// taps the test sends.
class FakeMessaging implements PushMessaging {
  FakeMessaging({this.state = PushPermission.notAsked, this.answer});

  PushPermission state;

  /// What the person picks when asked; null leaves it as it was.
  final PushPermission? answer;
  int asked = 0;
  String fid = 'fid-1';
  bool failing = false;
  PushTap? opening;
  final ids = StreamController<String>.broadcast();
  final tapped = StreamController<PushTap>.broadcast();

  @override
  String get platform => 'android';

  @override
  Future<PushPermission> permission() async => state;

  @override
  Future<PushPermission> requestPermission() async {
    asked++;
    if (answer != null) state = answer!;
    return state;
  }

  @override
  Future<String?> installationId() async {
    if (failing) throw TimeoutException('no network');
    return fid;
  }

  @override
  Stream<String> get idChanges => ids.stream;

  @override
  Future<PushTap?> initialTap() async => opening;

  @override
  Stream<PushTap> get taps => tapped.stream;
}

class MemoryDevices implements DeviceRepository {
  final saved = <String, Set<String>>{};

  @override
  Future<void> save(String uid, String fid, String platform) async =>
      (saved[uid] ??= {}).add(fid);

  @override
  Future<void> remove(String uid, String fid) async => saved[uid]?.remove(fid);

  @override
  Future<void> removeAll(String uid) async => saved.remove(uid);
}

SeedShopRepository freshSeed() => SeedShopRepository.fromJson(
  File('assets/seed/shops.json').readAsStringSync(),
);

void main() {
  group('asking and saving', () {
    late FakeMessaging messaging;
    late MemoryDevices devices;
    late PushService push;

    void setUpWith(FakeMessaging m) {
      messaging = m;
      devices = MemoryDevices();
      push = PushService(messaging: messaging, devices: devices);
    }

    test('asks once, the first time, and saves the phone if allowed', () async {
      setUpWith(FakeMessaging(answer: PushPermission.granted));
      await push.ask('asha');
      expect(messaging.asked, 1);
      expect(devices.saved['asha'], {'fid-1'});
      await push.ask('asha');
      expect(messaging.asked, 1, reason: 'already answered');
    });

    test('a no is respected: nothing saved, never asked again', () async {
      setUpWith(FakeMessaging(answer: PushPermission.denied));
      await push.ask('asha');
      await push.ask('asha');
      expect(messaging.asked, 1);
      expect(devices.saved, isEmpty);
    });

    test(
      'signing in only saves the phone if already allowed; never asks',
      () async {
        setUpWith(FakeMessaging());
        await push.register('asha');
        expect(messaging.asked, 0);
        expect(devices.saved, isEmpty);
        messaging.state = PushPermission.granted;
        await push.register('asha');
        expect(devices.saved['asha'], {'fid-1'});
      },
    );

    test('a new ID from Firebase replaces the old one', () async {
      setUpWith(FakeMessaging(state: PushPermission.granted));
      await push.register('asha');
      messaging.ids.add('fid-2');
      await pumpEventQueue();
      expect(devices.saved['asha'], {'fid-2'});
    });

    test(
      'signing out removes this phone; someone else signing in gets it',
      () async {
        setUpWith(FakeMessaging(state: PushPermission.granted));
        await push.register('asha');
        await push.forget();
        expect(devices.saved['asha'], isEmpty);
        await push.register('ravi');
        expect(devices.saved['ravi'], {'fid-1'});
        expect(devices.saved['asha'], isEmpty);
      },
    );

    test('deleting the account removes every phone of theirs', () async {
      setUpWith(FakeMessaging(state: PushPermission.granted));
      await devices.save('asha', 'old-tablet', 'android');
      await push.register('asha');
      await push.forgetAll('asha');
      expect(devices.saved.containsKey('asha'), isFalse);
    });

    test('a failure never gets in the way', () async {
      setUpWith(FakeMessaging(state: PushPermission.granted)..failing = true);
      await push.ask('asha');
      expect(devices.saved, isEmpty);
    });

    test('a tap is read from the push’s data', () {
      final tap = PushTap.fromData({
        'orderId': 'o1',
        'shopId': 'doon-bakery',
        'for': 'owner',
      })!;
      expect(tap.orderId, 'o1');
      expect(tap.shopId, 'doon-bakery');
      expect(tap.forOwner, isTrue);
      expect(PushTap.fromData({'for': 'shopper'}), isNull);
      expect(PushTap.fromData({'orderId': 'o2'})!.forOwner, isFalse);
    });
  });

  group('in the app', () {
    late FakeMessaging messaging;
    late MemoryDevices devices;
    late MemoryOrdersRepository orders;

    Future<void> openApp(
      WidgetTester tester, {
      required AppUser signedIn,
      PushPermission state = PushPermission.notAsked,
    }) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      messaging = FakeMessaging(state: state, answer: PushPermission.granted);
      devices = MemoryDevices();
      orders = MemoryOrdersRepository();
      seedDemoOrders(orders);
      final push = PushService(messaging: messaging, devices: devices);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shopRepositoryProvider.overrideWithValue(freshSeed()),
            authRepositoryProvider.overrideWithValue(
              DemoAuthRepository(signedIn: signedIn),
            ),
            memoryOrdersProvider.overrideWithValue(orders),
            pushMessagingProvider.overrideWithValue(messaging),
            pushServiceProvider.overrideWithValue(push),
          ],
          child: const LocalShopApp(themeMode: ThemeMode.light),
        ),
      );
      await tester.pumpAndSettle();
    }

    const asha = AppUser(uid: 'demo-shopper', name: 'Asha');
    const owner = AppUser(uid: 'owner-doon-bakery', name: 'Doon Bakery');

    testWidgets('opening the app doesn’t ask', (tester) async {
      await openApp(tester, signedIn: asha);
      expect(messaging.asked, 0);
      expect(devices.saved, isEmpty);
    });

    testWidgets('opening the app saves a phone that allowed it', (
      tester,
    ) async {
      await openApp(tester, signedIn: asha, state: PushPermission.granted);
      expect(messaging.asked, 0);
      expect(devices.saved['demo-shopper'], {'fid-1'});
    });

    testWidgets('the first order is when it asks', (tester) async {
      await openApp(tester, signedIn: asha);
      await tester.tap(find.text('Doon Bakery'));
      await tester.pumpAndSettle();
      final rusk = find.ancestor(
        of: find.text('Rusk, 300 g'),
        matching: find.byType(ListTile),
      );
      await tester.tap(find.descendant(of: rusk, matching: find.text('Add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Cart, 1 items'));
      await tester.pumpAndSettle();
      expect(messaging.asked, 0);
      await tester.tap(find.text('Pay ₹90 with UPI'));
      await tester.pumpAndSettle();
      expect(find.text('Your orders'), findsOneWidget);
      expect(messaging.asked, 1);
      expect(devices.saved['demo-shopper'], {'fid-1'});
    });

    testWidgets('a shopper’s tapped push opens their order, picked out', (
      tester,
    ) async {
      await openApp(tester, signedIn: asha, state: PushPermission.granted);
      messaging.tapped.add(
        const PushTap(
          orderId: 'demo-a7k2q9',
          shopId: 'doon-bakery',
          forOwner: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(OrdersScreen), findsOneWidget);
      final card = tester.widget<Card>(
        find
            .ancestor(
              of: find.text('2 × Rusk, 300 g'),
              matching: find.byType(Card),
            )
            .first,
      );
      final scheme = Theme.of(tester.element(find.byType(OrdersScreen)))
          .colorScheme;
      expect(card.color, scheme.secondaryContainer);
    });

    testWidgets('an owner’s tapped push opens the dashboard at that order', (
      tester,
    ) async {
      await openApp(tester, signedIn: owner, state: PushPermission.granted);
      messaging.tapped.add(
        const PushTap(
          orderId: 'demo-b3m8x1',
          shopId: 'doon-bakery',
          forOwner: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(OwnerDashboard), findsOneWidget);
      // That order is the picked one: R marks it ready, not the new order
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(orders.find('demo-b3m8x1')!.status, OrderStatus.ready);
      expect(orders.find('demo-a7k2q9')!.status, OrderStatus.placed);
    });

    testWidgets('a push that opened the app from closed opens its order', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final m = FakeMessaging(state: PushPermission.granted)
        ..opening = const PushTap(
          orderId: 'demo-a7k2q9',
          shopId: 'doon-bakery',
          forOwner: false,
        );
      final o = MemoryOrdersRepository();
      seedDemoOrders(o);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shopRepositoryProvider.overrideWithValue(freshSeed()),
            authRepositoryProvider.overrideWithValue(
              DemoAuthRepository(signedIn: asha),
            ),
            memoryOrdersProvider.overrideWithValue(o),
            pushMessagingProvider.overrideWithValue(m),
          ],
          child: const LocalShopApp(themeMode: ThemeMode.light),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(OrdersScreen), findsOneWidget);
    });

    testWidgets('an owner opening their shop is asked', (tester) async {
      await openApp(tester, signedIn: owner);
      expect(messaging.asked, 0);
      await tester.tap(find.byTooltip('Your shop'));
      await tester.pumpAndSettle();
      expect(messaging.asked, 1);
      expect(devices.saved['owner-doon-bakery'], {'fid-1'});
    });

    testWidgets('signing out removes this phone', (tester) async {
      await openApp(tester, signedIn: asha, state: PushPermission.granted);
      expect(devices.saved['demo-shopper'], {'fid-1'});
      await tester.tap(find.byTooltip('Your account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(devices.saved['demo-shopper'], isEmpty);
    });
  });
}
