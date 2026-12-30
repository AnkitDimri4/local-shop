import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/features/auth/account.dart';
import 'package:local_shop/features/auth/auth.dart';
import 'package:local_shop/features/cart/cart.dart';
import 'package:local_shop/features/orders/checkout.dart';
import 'package:local_shop/features/orders/orders.dart';
import 'package:local_shop/features/shops/shop.dart';
import 'package:local_shop/features/shops/shop_repository.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

/// Razorpay's checkout, standing in: answers what the test says, and remembers
/// what it was opened with.
class FakeGateway implements RazorpayGateway {
  FakeGateway(this.outcome);

  final RazorpayOutcome outcome;
  Map<String, Object?>? openedWith;

  @override
  Future<RazorpayOutcome> pay({
    required String keyId,
    required String razorpayOrderId,
    required int amountPaise,
    required String shopName,
    required String phone,
  }) async {
    openedWith = {
      'keyId': keyId,
      'razorpayOrderId': razorpayOrderId,
      'amountPaise': amountPaise,
      'shopName': shopName,
      'phone': phone,
    };
    return outcome;
  }
}

void main() {
  group('checkout through the Cloud Functions', () {
    late List<(String, Map<String, Object?>)> calls;

    Future<Map<String, Object?>> functions(
      String name,
      Map<String, Object?> data,
    ) async {
      calls.add((name, data));
      return switch (name) {
        'createOrder' => {
          'orderId': 'o1',
          'razorpayOrderId': 'order_1',
          'amountPaise': 10500,
          'keyId': 'rzp_test_x',
          'shopName': 'Doon Bakery',
        },
        _ => {'placed': true},
      };
    }

    setUp(() => calls = []);

    test('paid: Razorpay opens for the server’s order, then the payment is verified', () async {
      final gateway = FakeGateway(
        const RazorpayPaid(paymentId: 'pay_1', signature: 'sig'),
      );
      final service = FirebaseCheckoutService(
        call: functions,
        gateway: gateway,
      );
      final result = await service.checkout(phone: '+919876543210');

      expect(result, isA<CheckoutPlaced>());
      expect((result as CheckoutPlaced).orderId, 'o1');
      expect(gateway.openedWith, {
        'keyId': 'rzp_test_x',
        'razorpayOrderId': 'order_1',
        'amountPaise': 10500,
        'shopName': 'Doon Bakery',
        'phone': '+919876543210',
      });
      expect(calls.map((c) => c.$1), ['createOrder', 'verifyPayment']);
      expect(calls.last.$2, {
        'orderId': 'o1',
        'paymentId': 'pay_1',
        'signature': 'sig',
      });
    });

    test(
      'closed without paying: nothing is verified, and the cart stays',
      () async {
        final service = FirebaseCheckoutService(
          call: functions,
          gateway: FakeGateway(const RazorpayClosed()),
        );
        expect(await service.checkout(phone: ''), isA<CheckoutCancelled>());
        expect(calls.map((c) => c.$1), ['createOrder']);
      },
    );

    test('a failed payment shows Razorpay’s reason', () async {
      final service = FirebaseCheckoutService(
        call: functions,
        gateway: FakeGateway(const RazorpayError('Your bank declined it.')),
      );
      final result = await service.checkout(phone: '');
      expect((result as CheckoutFailed).message, 'Your bank declined it.');
    });

    test('a refusal from the functions shows their message', () async {
      final service = FirebaseCheckoutService(
        call: (name, data) async => throw FirebaseFunctionsException(
          code: 'failed-precondition',
          message: 'Doon Bakery has only 1 of White bread.',
        ),
        gateway: FakeGateway(const RazorpayClosed()),
      );
      final result = await service.checkout(phone: '');
      expect(
        (result as CheckoutFailed).message,
        'Doon Bakery has only 1 of White bread.',
      );
    });

    test('cancelling asks the functions, which refund a paid order', () async {
      final service = FirebaseCheckoutService(
        call: functions,
        gateway: FakeGateway(const RazorpayClosed()),
      );
      await service.cancel('o1');
      expect(calls.single.$1, 'updateOrderStatus');
      expect(calls.single.$2, {'orderId': 'o1', 'status': 'cancelled'});
    });
  });

  group('an order', () {
    test('is read from Firestore with its lines, status and when', () {
      final order = ShopOrder.fromMap('o1', {
        'shopId': 'doon',
        'shopName': 'Doon Bakery',
        'lines': [
          {
            'itemId': 'bread',
            'name': 'White bread',
            'qty': 2,
            'pricePaise': 4000,
          },
        ],
        'totalPaise': 8000,
        'status': 'accepted',
        'payment': 'paid',
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 15)),
      });
      expect(order.lines.single.name, 'White bread');
      expect(order.status, OrderStatus.accepted);
      expect(order.status.label, 'Accepted by the shop');
      expect(order.createdAt, DateTime(2026, 12, 15));
      expect(order.shopperCanCancel, isFalse);
    });

    test('can be cancelled by the shopper only before the shop accepts it', () {
      ShopOrder at(OrderStatus s) => ShopOrder(
        id: 'o',
        shopId: 's',
        shopName: 'S',
        lines: const [],
        totalPaise: 0,
        status: s,
      );
      expect(at(OrderStatus.awaitingPayment).shopperCanCancel, isTrue);
      expect(at(OrderStatus.placed).shopperCanCancel, isTrue);
      expect(at(OrderStatus.accepted).shopperCanCancel, isFalse);
      expect(at(OrderStatus.collected).shopperCanCancel, isFalse);
    });

    test('an unknown status reads as waiting for payment, not as placed', () {
      expect(OrderStatus.from('something-new'), OrderStatus.awaitingPayment);
    });
  });

  group('the demo checkout', () {
    const bread = Item(
      id: 'bread',
      name: 'White bread',
      category: 'Breads',
      pricePaise: 4000,
      stock: 5,
    );

    test(
      'places a paid order at the catalogue’s prices and empties the cart',
      () async {
        final cart = MemoryCartRepository();
        final orders = MemoryOrdersRepository();
        await cart.setQty(itemId: 'bread', shopId: 'doon', qty: 2);
        final service = DemoCheckoutService(
          uid: 'u1',
          cart: cart,
          orders: orders,
          shops: const [
            Shop(id: 'doon', name: 'Doon Bakery', area: 'Paltan Bazaar'),
          ],
          items: (_) => const [bread],
        );
        final result = await service.checkout(phone: '');
        final placed = orders.find((result as CheckoutPlaced).orderId)!;
        expect(placed.totalPaise, 8000);
        expect(placed.shopName, 'Doon Bakery');
        expect(placed.payment, 'paid');
        expect(cart.current, isEmpty);

        await service.cancel(placed.id);
        final cancelled = orders.find(placed.id)!;
        expect(cancelled.status, OrderStatus.cancelled);
        expect(cancelled.payment, 'refunded');
      },
    );

    test('an item gone from the catalogue stops the checkout', () async {
      final cart = MemoryCartRepository();
      await cart.setQty(itemId: 'cake', shopId: 'doon', qty: 1);
      final service = DemoCheckoutService(
        uid: 'u1',
        cart: cart,
        orders: MemoryOrdersRepository(),
        shops: const [],
        items: (_) => const [bread],
      );
      expect(await service.checkout(phone: ''), isA<CheckoutFailed>());
      expect(cart.current, hasLength(1));
    });
  });

  group('the screens', () {
    final seed = SeedShopRepository.fromJson(
      File('assets/seed/shops.json').readAsStringSync(),
    );

    Future<void> openCartWithRusk(
      WidgetTester tester, {
      AppUser? signedIn,
    }) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shopRepositoryProvider.overrideWithValue(seed),
            authRepositoryProvider.overrideWithValue(
              DemoAuthRepository(signedIn: signedIn),
            ),
          ],
          child: const LocalShopApp(themeMode: ThemeMode.light),
        ),
      );
      await tester.pumpAndSettle();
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
    }

    testWidgets('signed out, the cart asks them to sign in to pay', (
      tester,
    ) async {
      await openCartWithRusk(tester);
      await tester.tap(find.text('Sign in to pay'));
      await tester.pumpAndSettle();
      expect(find.text('Continue with Google'), findsOneWidget);
    });

    testWidgets(
      'signed in, paying places the order and shows it; cancelling refunds it',
      (tester) async {
        await openCartWithRusk(
          tester,
          signedIn: const AppUser(uid: 'u1', name: 'Asha'),
        );
        await tester.tap(find.text('Pay ₹90 with UPI'));
        await tester.pumpAndSettle();

        expect(find.text('Your orders'), findsOneWidget);
        expect(find.text('Doon Bakery'), findsOneWidget);
        expect(find.text('1 × Rusk, 300 g'), findsOneWidget);
        expect(find.text('Placed'), findsOneWidget);
        expect(find.text('Total ₹90'), findsOneWidget);

        await tester.tap(find.text('Cancel order'));
        await tester.pumpAndSettle();
        expect(find.textContaining('goes back to you in full'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Cancel order'));
        await tester.pumpAndSettle();
        expect(find.text('Cancelled'), findsOneWidget);
        expect(find.text('Refunded in full'), findsOneWidget);
      },
    );
  });
}
