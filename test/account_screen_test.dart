import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/app.dart';
import 'package:local_shop/features/auth/account.dart';
import 'package:local_shop/features/auth/auth.dart';
import 'package:local_shop/features/owner/owner_dashboard.dart';
import 'package:local_shop/features/shops/shop_repository.dart';
import 'package:local_shop/features/shops/shops_provider.dart';
import 'package:material_ui/material_ui.dart';

final seed = SeedShopRepository.fromJson(
  File('assets/seed/shops.json').readAsStringSync(),
);

Future<DemoAuthRepository> _openAccount(
  WidgetTester tester, {
  AppUser? signedIn,
}) async {
  // A tall phone, so the whole account screen is built without scrolling
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final auth = DemoAuthRepository(signedIn: signedIn);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        shopRepositoryProvider.overrideWithValue(seed),
        authRepositoryProvider.overrideWithValue(auth),
      ],
      child: const LocalShopApp(themeMode: ThemeMode.light),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Your account'));
  await tester.pumpAndSettle();
  return auth;
}

void main() {
  testWidgets('signed out: Google, or a phone number and a code', (
    tester,
  ) async {
    await _openAccount(tester);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Text me a code'), findsOneWidget);
    expect(find.textContaining('Demo sign-in'), findsOneWidget);
  });

  testWidgets('Google signs in, and the profile starts with their name', (
    tester,
  ) async {
    await _openAccount(tester);
    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();

    expect(find.text('Signed in as Demo shopper'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Demo shopper'), findsOneWidget);
  });

  testWidgets(
    'a phone number that isn’t one is refused before any text is sent',
    (tester) async {
      await _openAccount(tester);
      await tester.enterText(find.byType(TextField), '12345');
      await tester.tap(find.text('Text me a code'));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a 10-digit Indian mobile number.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'phone: the code is asked for, a wrong one is refused, the right one signs in',
    (tester) async {
      await _openAccount(tester);
      await tester.enterText(find.byType(TextField), '98765 43210');
      await tester.tap(find.text('Text me a code'));
      await tester.pumpAndSettle();
      expect(
        find.text('We texted a 6-digit code to +919876543210.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), '000000');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(
        find.text('That code isn’t right. Check the text and try again.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byType(TextField),
        DemoAuthRepository.demoCode,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Signed in as +919876543210'), findsOneWidget);
    },
  );

  testWidgets('the profile saves, and refuses a number that isn’t a mobile', (
    tester,
  ) async {
    await _openAccount(
      tester,
      signedIn: const AppUser(uid: 'u1', name: 'Asha'),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Mobile number'),
      '123',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('10-digit Indian mobile number'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Mobile number'),
      '9876543210',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Address for deliveries'),
      'Rajpur Road',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Saved.'), findsOneWidget);
    expect(find.widgetWithText(TextField, '+919876543210'), findsOneWidget);
  });

  testWidgets('a shop’s owner can open the shop they run', (tester) async {
    await _openAccount(
      tester,
      signedIn: const AppUser(uid: 'owner-doon-bakery', name: 'Doon owner'),
    );
    expect(find.text('Run Doon Bakery'), findsOneWidget);
    await tester.tap(find.text('Run Doon Bakery'));
    await tester.pumpAndSettle();
    expect(find.byType(OwnerDashboard), findsOneWidget);
  });

  testWidgets('sign out goes back to the sign-in options', (tester) async {
    final auth = await _openAccount(
      tester,
      signedIn: const AppUser(uid: 'u1', name: 'Asha'),
    );
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(auth.currentUser, isNull);
    expect(find.text('Continue with Google'), findsOneWidget);
  });

  testWidgets('delete asks first; keeping the account changes nothing', (
    tester,
  ) async {
    final auth = await _openAccount(
      tester,
      signedIn: const AppUser(uid: 'u1', name: 'Asha'),
    );
    await tester.tap(find.text('Delete my account'));
    await tester.pumpAndSettle();
    expect(find.text('Delete your account?'), findsOneWidget);

    await tester.tap(find.text('Keep my account'));
    await tester.pumpAndSettle();
    expect(auth.currentUser?.uid, 'u1');

    await tester.tap(find.text('Delete my account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete everything'));
    await tester.pumpAndSettle();
    expect(auth.currentUser, isNull);
    expect(find.text('Continue with Google'), findsOneWidget);
  });
}
