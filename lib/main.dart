import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'features/shops/shop_repository.dart';
import 'features/shops/shops_provider.dart';

/// Where the shops come from, chosen when the app is built:
///   (nothing)                        the seed file's shops, no Firebase needed
///   --dart-define=FIRESTORE=true     Firestore (once FIL-147 adds the config)
///   --dart-define=EMULATOR=true      Firestore's local emulator, port 8085
const bool useFirestore = bool.fromEnvironment('FIRESTORE');
const bool useEmulator = bool.fromEnvironment('EMULATOR');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final ShopRepository shops;
  if (useFirestore || useEmulator) {
    await Firebase.initializeApp();
    final db = FirebaseFirestore.instance;
    if (useEmulator) db.useFirestoreEmulator('127.0.0.1', 8085);
    shops = FirestoreShopRepository(db);
  } else {
    shops = SeedShopRepository.fromJson(
      await rootBundle.loadString('assets/seed/shops.json'),
    );
  }
  runApp(
    ProviderScope(
      overrides: [shopRepositoryProvider.overrideWithValue(shops)],
      child: const LocalShopApp(),
    ),
  );
}
