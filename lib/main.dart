import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'features/auth/account.dart';
import 'features/auth/auth.dart';
import 'features/experiment/experiment.dart';
import 'features/orders/orders.dart';
import 'features/orders/orders_providers.dart';
import 'features/owner/owner.dart';
import 'features/push/push.dart';
import 'features/shops/shop_repository.dart';
import 'features/shops/shops_provider.dart';

/// Where the shops come from, chosen when the app is built:
///   (nothing)                        the seed file's shops, no Firebase needed
///   --dart-define=FIRESTORE=true     Firestore (once FIL-147 adds the config)
///   --dart-define=EMULATOR=true      the local emulators: Firestore on 8085,
///                                    Authentication on 9099, Functions on 5001
const bool useFirestore = bool.fromEnvironment('FIRESTORE');
const bool useEmulator = bool.fromEnvironment('EMULATOR');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final overrides = <Override>[];
  if (useFirestore || useEmulator) {
    await Firebase.initializeApp();
    final db = FirebaseFirestore.instance;
    final auth = FirebaseAuth.instance;
    if (useEmulator) {
      db.useFirestoreEmulator('127.0.0.1', 8085);
      await auth.useAuthEmulator('127.0.0.1', 9099);
    }
    final functions = FirebaseFunctions.instanceFor(region: 'asia-south1');
    if (experimentsSupported && !useEmulator) {
      // The checkout A/B test (FIL-154): the button's version, and its events
      final experiments = FirebaseExperiments(FirebaseRemoteConfig.instance);
      unawaited(experiments.start());
      overrides.addAll([
        experimentsProvider.overrideWithValue(experiments),
        analyticsProvider.overrideWithValue(
          FirebaseAnalyticsEvents(FirebaseAnalytics.instance),
        ),
      ]);
    }
    if (useEmulator) functions.useFunctionsEmulator('127.0.0.1', 5001);
    overrides.addAll([
      if (FirebasePushMessaging.supported)
        pushMessagingProvider.overrideWithValue(
          FirebasePushMessaging(FirebaseMessaging.instance),
        ),
      firestoreProvider.overrideWithValue(db),
      functionsProvider.overrideWithValue(functions),
      authRepositoryProvider.overrideWithValue(FirebaseAuthRepository(auth)),
      shopRepositoryProvider.overrideWithValue(FirestoreShopRepository(db)),
    ]);
  } else {
    // No Firebase: the seed file's shops, demo sign-in (account.dart), and
    // two orders waiting at Doon Bakery for the owner's app to show
    final orders = MemoryOrdersRepository();
    seedDemoOrders(orders);
    overrides.addAll([
      shopRepositoryProvider.overrideWithValue(
        SeedShopRepository.fromJson(
          await rootBundle.loadString('assets/seed/shops.json'),
        ),
      ),
      memoryOrdersProvider.overrideWithValue(orders),
    ]);
  }
  runApp(ProviderScope(overrides: overrides, child: const LocalShopApp()));
}
