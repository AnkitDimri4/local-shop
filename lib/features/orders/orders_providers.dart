import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/account.dart';
import '../cart/cart.dart';
import '../cart/cart_controller.dart';
import '../shops/shops_provider.dart';
import 'checkout.dart';
import 'orders.dart';

/// The Cloud Functions, when the app runs with Firebase; null with the seed
/// file. main.dart sets it.
final functionsProvider = Provider<FirebaseFunctions?>((ref) => null);

final memoryOrdersProvider = Provider<MemoryOrdersRepository>(
  (ref) => MemoryOrdersRepository(),
);

final ordersRepositoryProvider = Provider<OrdersRepository>((ref) {
  final db = ref.watch(firestoreProvider);
  return db == null
      ? ref.watch(memoryOrdersProvider)
      : FirestoreOrdersRepository(db);
});

/// The signed-in shopper's orders, newest first; none when signed out.
final myOrdersProvider = StreamProvider<List<ShopOrder>>((ref) {
  final uid = ref.watch(currentUserProvider.select((u) => u.value?.uid));
  if (uid == null) return Stream.value(const []);
  return ref.watch(ordersRepositoryProvider).mine(uid);
});

/// Paying for the cart: through the Cloud Functions and Razorpay with Firebase,
/// or a labelled demo without. Null when no one is signed in.
final checkoutServiceProvider = Provider<CheckoutService?>((ref) {
  final uid = ref.watch(currentUserProvider.select((u) => u.value?.uid));
  if (uid == null) return null;
  final functions = ref.watch(functionsProvider);
  if (functions != null) return FirebaseCheckoutService.of(functions);
  final cart = ref.watch(cartRepositoryProvider);
  return DemoCheckoutService(
    uid: uid,
    cart: cart is MemoryCartRepository ? cart : ref.watch(memoryCartProvider),
    orders: ref.watch(memoryOrdersProvider),
    shops: ref.watch(shopsProvider).value ?? const [],
    items: (shopId) => ref.read(itemsProvider(shopId)).value ?? const [],
  );
});
