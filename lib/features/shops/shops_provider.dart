import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'shop.dart';
import 'shop_repository.dart';

/// Where shops come from. main.dart sets it: the seed file now, Firestore once
/// Firebase is set up (FIL-147). Tests set their own.
final shopRepositoryProvider = Provider<ShopRepository>(
  (ref) => throw UnimplementedError('Set shopRepositoryProvider in main.dart'),
);

/// The shops near the shopper.
final shopsProvider = StreamProvider<List<Shop>>(
  (ref) => ref.watch(shopRepositoryProvider).shops(),
);

/// One shop's catalogue.
final itemsProvider = StreamProvider.family<List<Item>, String>(
  (ref, shopId) => ref.watch(shopRepositoryProvider).items(shopId),
);
