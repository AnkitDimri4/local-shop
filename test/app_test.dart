import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/core/theme.dart';
import 'package:local_shop/features/shops/shop.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

Widget _app({List<Shop>? shops, ThemeMode themeMode = ThemeMode.light}) {
  return ProviderScope(
    overrides: [if (shops != null) shopsProvider.overrideWithValue(shops)],
    child: LocalShopApp(themeMode: themeMode),
  );
}

void main() {
  testWidgets(
    'opens to the home screen, with a note while there are no shops',
    (tester) async {
      await tester.pumpWidget(_app());

      expect(find.text('Local Shop'), findsOneWidget);
      expect(find.text('No shops near you yet'), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);
    },
  );

  testWidgets('lists the shops the provider gives, by name and area', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        shops: const [
          Shop(id: 'a', name: 'Sharma General Store', area: 'Rajpur Road'),
          Shop(id: 'b', name: 'Doon Bakery', area: 'Paltan Bazaar'),
        ],
      ),
    );

    expect(find.text('Sharma General Store'), findsOneWidget);
    expect(find.text('Paltan Bazaar'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(2));
    expect(find.text('No shops near you yet'), findsNothing);
  });

  testWidgets('builds in the dark theme too, from the same seed colour', (
    tester,
  ) async {
    await tester.pumpWidget(_app(themeMode: ThemeMode.dark));

    final context = tester.element(find.text('Local Shop'));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(AppTheme.dark.colorScheme.brightness, Brightness.dark);
    expect(AppTheme.light.colorScheme.brightness, Brightness.light);
  });
}
