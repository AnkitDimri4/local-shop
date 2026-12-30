import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/features/auth/account.dart';
import 'package:local_shop/features/auth/auth.dart';
import 'package:local_shop/features/experiment/experiment.dart';
import 'package:local_shop/features/orders/checkout.dart';
import 'package:local_shop/features/orders/orders_providers.dart';
import 'package:local_shop/features/shops/shop_repository.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

/// A checkout that only answers what the test says.
class FixedCheckout implements CheckoutService {
  FixedCheckout(this.result);

  final CheckoutResult result;

  @override
  Future<CheckoutResult> checkout({required String phone}) async => result;

  @override
  Future<void> cancel(String orderId) async {}
}

void main() {
  group('the button’s two versions', () {
    test('read from Remote Config’s value; anything else is the control', () {
      expect(CheckoutButton.from('pay_with_upi'), CheckoutButton.payWithUpi);
      expect(CheckoutButton.from('place_order'), CheckoutButton.placeOrder);
      expect(CheckoutButton.from('Place Order'), CheckoutButton.payWithUpi);
      expect(CheckoutButton.from(''), CheckoutButton.payWithUpi);
      expect(CheckoutButton.from(null), CheckoutButton.payWithUpi);
    });

    test('both say the total', () {
      expect(CheckoutButton.payWithUpi.label(9000), 'Pay ₹90 with UPI');
      expect(
        CheckoutButton.placeOrder.label(125050),
        'Place order · ₹1,250.50',
      );
    });

    test('without Firebase, the control', () {
      expect(
        const FixedExperiments().checkoutButton,
        CheckoutButton.payWithUpi,
      );
    });
  });

  group('the cart', () {
    late MemoryAnalytics analytics;

    Future<void> openCartWithRusk(
      WidgetTester tester, {
      CheckoutButton version = CheckoutButton.payWithUpi,
      CheckoutService? checkout,
    }) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      analytics = MemoryAnalytics();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shopRepositoryProvider.overrideWithValue(
              SeedShopRepository.fromJson(
                File('assets/seed/shops.json').readAsStringSync(),
              ),
            ),
            authRepositoryProvider.overrideWithValue(
              DemoAuthRepository(
                signedIn: const AppUser(uid: 'u1', name: 'Asha'),
              ),
            ),
            experimentsProvider.overrideWithValue(FixedExperiments(version)),
            analyticsProvider.overrideWithValue(analytics),
            if (checkout != null)
              checkoutServiceProvider.overrideWithValue(checkout),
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

    List<String> names() => [for (final (name, _) in analytics.events) name];

    testWidgets('shows the version this phone was given', (tester) async {
      await openCartWithRusk(tester, version: CheckoutButton.placeOrder);
      expect(find.text('Place order · ₹90'), findsOneWidget);
      expect(find.text('Pay ₹90 with UPI'), findsNothing);
    });

    testWidgets('opening it, paying and the order placed are three events', (
      tester,
    ) async {
      await openCartWithRusk(tester);
      expect(names(), ['begin_checkout']);
      expect(analytics.events.first.$2, {
        'shop_id': 'doon-bakery',
        'value': 9000,
      });

      await tester.tap(find.text('Pay ₹90 with UPI'));
      await tester.pumpAndSettle();
      expect(names(), ['begin_checkout', 'add_payment_info', 'purchase']);
      final purchase = analytics.events.last.$2;
      expect(purchase['shop_id'], 'doon-bakery');
      expect(purchase['value'], 9000);
      expect(purchase['order_id'], isA<String>());
    });

    testWidgets('a payment cancelled or failed isn’t counted as done', (
      tester,
    ) async {
      await openCartWithRusk(
        tester,
        version: CheckoutButton.placeOrder,
        checkout: FixedCheckout(const CheckoutCancelled()),
      );
      await tester.tap(find.text('Place order · ₹90'));
      await tester.pumpAndSettle();
      expect(names(), ['begin_checkout', 'add_payment_info']);
      expect(
        find.text('Payment cancelled. Your cart is still here.'),
        findsOneWidget,
      );
    });

    testWidgets('the events carry no name, phone or cart contents', (
      tester,
    ) async {
      await openCartWithRusk(tester);
      await tester.tap(find.text('Pay ₹90 with UPI'));
      await tester.pumpAndSettle();
      for (final (_, params) in analytics.events) {
        expect(
          params.keys.toSet().difference({'shop_id', 'value', 'order_id'}),
          isEmpty,
        );
      }
    });
  });
}
