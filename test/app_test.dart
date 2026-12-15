import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/core/theme.dart';
import 'package:local_shop/features/cart/cart.dart';
import 'package:local_shop/features/cart/cart_controller.dart';
import 'package:local_shop/features/shops/shop_repository.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

final seed = SeedShopRepository.fromJson(
  File('assets/seed/shops.json').readAsStringSync(),
);

Widget _app({ShopRepository? shops, ThemeMode themeMode = ThemeMode.light}) {
  return ProviderScope(
    overrides: [
      shopRepositoryProvider.overrideWithValue(shops ?? seed),
      cartRepositoryProvider.overrideWithValue(MemoryCartRepository()),
    ],
    child: LocalShopApp(themeMode: themeMode),
  );
}

/// Opens a shop from the home screen.
Future<void> _openShop(WidgetTester tester, String name) async {
  await tester.tap(find.text(name));
  await tester.pumpAndSettle();
}

/// Taps "Add" (or "One more") on an item's row.
Future<void> _addTo(WidgetTester tester, String item) async {
  final row = find.ancestor(
    of: find.text(item),
    matching: find.byType(ListTile),
  );
  await tester.scrollUntilVisible(
    row,
    200,
    scrollable: find.byType(Scrollable).last,
  );
  final add = find.descendant(of: row, matching: find.text('Add'));
  await tester.tap(
    add.evaluate().isNotEmpty
        ? add
        : find.descendant(
            of: row,
            matching: find.byIcon(Icons.add_circle_outline),
          ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists the shops, with what they sell and where', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('Doon Bakery'), findsOneWidget);
    expect(find.text('Bakery · Paltan Bazaar'), findsOneWidget);
    expect(find.text('Sharma General Store'), findsOneWidget);
    expect(find.text('Ganga Medical Hall'), findsOneWidget);
  });

  testWidgets('the search narrows the shops, and says when none match', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'clock tower');
    await tester.pump();
    expect(find.text('Ganga Medical Hall'), findsOneWidget);
    expect(find.text('Doon Bakery'), findsNothing);

    await tester.enterText(find.byType(TextField), 'shoes');
    await tester.pump();
    expect(find.text('No shops match "shoes"'), findsOneWidget);
  });

  testWidgets('with no shops yet, says so', (tester) async {
    await tester.pumpWidget(
      _app(shops: SeedShopRepository(const [], const {})),
    );
    await tester.pumpAndSettle();
    expect(find.text('No shops near you yet'), findsOneWidget);
  });

  testWidgets(
    'a shop shows its catalogue by category, and sold-out items can’t be added',
    (tester) async {
      await tester.pumpWidget(_app());
      await tester.pumpAndSettle();
      await _openShop(tester, 'Doon Bakery');

      expect(find.text('Biscuits'), findsOneWidget); // first category
      expect(find.text('₹180'), findsOneWidget); // Atta biscuits, 18000 paise

      final samosa = find.ancestor(
        of: find.text('Bun samosa'),
        matching: find.byType(ListTile),
      );
      await tester.scrollUntilVisible(
        samosa,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        find.descendant(of: samosa, matching: find.text('₹30 · Out of stock')),
        findsOneWidget,
      );
      final soldOut = tester.widget<FilledButton>(
        find.descendant(of: samosa, matching: find.byType(FilledButton)),
      );
      expect(soldOut.onPressed, isNull);
    },
  );

  testWidgets('adding fills the cart; the cart shows the lines and the total', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await _openShop(tester, 'Doon Bakery');

    await _addTo(tester, 'Rusk, 300 g'); // ₹90
    await _addTo(tester, 'Rusk, 300 g');
    await _addTo(tester, 'Veg puff'); // ₹25
    expect(find.byTooltip('Cart, 3 items'), findsOneWidget);

    await tester.tap(find.byTooltip('Cart, 3 items'));
    await tester.pumpAndSettle();
    expect(find.text('From Doon Bakery'), findsOneWidget);
    expect(find.text('2 × ₹90 = ₹180'), findsOneWidget);
    expect(find.text('₹205'), findsOneWidget); // the total

    await tester.tap(find.byTooltip('One fewer Rusk, 300 g'));
    await tester.pumpAndSettle();
    expect(find.text('₹115'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove Rusk, 300 g'));
    await tester.tap(find.byTooltip('Remove Veg puff'));
    await tester.pumpAndSettle();
    expect(find.text('Your cart is empty.'), findsOneWidget);
  });

  testWidgets('stops at what the shop has, and says so', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await _openShop(tester, 'Doon Bakery');

    for (var i = 0; i < 3; i++) {
      await _addTo(tester, 'Black forest, 500 g'); // stock 3
    }
    await _addTo(tester, 'Black forest, 500 g');
    expect(
      find.text('That’s all Doon Bakery has of Black forest, 500 g.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Cart, 3 items'), findsOneWidget);
  });

  testWidgets('an item from another shop asks before starting a new cart', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await _openShop(tester, 'Doon Bakery');
    await _addTo(tester, 'Veg puff');
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _openShop(tester, 'Sharma General Store');
    await _addTo(tester, 'Sugar, 1 kg');
    expect(find.text('Start a new cart?'), findsOneWidget);

    await tester.tap(find.text('Keep my cart'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Cart, 1 items'), findsOneWidget);

    await _addTo(tester, 'Sugar, 1 kg');
    await tester.tap(find.text('Start new cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cart, 1 items'));
    await tester.pumpAndSettle();
    expect(find.text('From Sharma General Store'), findsOneWidget);
    expect(find.text('Sugar, 1 kg'), findsOneWidget);
  });

  testWidgets('builds in the dark theme too, from the same seed colour', (
    tester,
  ) async {
    await tester.pumpWidget(_app(themeMode: ThemeMode.dark));
    await tester.pumpAndSettle();

    final context = tester.element(find.text('Local Shop'));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(AppTheme.dark.colorScheme.brightness, Brightness.dark);
    expect(AppTheme.light.colorScheme.brightness, Brightness.light);
  });

  test('the cart button counts items, not lines', () {
    const lines = [
      CartLine(itemId: 'a', shopId: 's', qty: 2),
      CartLine(itemId: 'b', shopId: 's', qty: 1),
    ];
    expect(CartController.count(lines), 3);
  });
}
