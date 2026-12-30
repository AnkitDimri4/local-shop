import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cart/cart.dart';
import '../cart/cart_controller.dart';
import '../push/push.dart';
import '../shops/shop.dart';
import '../shops/shops_provider.dart';
import 'auth.dart';

/// Firestore when the app runs with Firebase; null with the seed file. main.dart
/// sets it.
final firestoreProvider = Provider<FirebaseFirestore?>((ref) => null);

/// How people sign in. main.dart sets Firebase's; without Firebase it's the demo.
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => DemoAuthRepository(),
);

final currentUserProvider = StreamProvider<AppUser?>(
  (ref) => ref.watch(authRepositoryProvider).user(),
);

final profileRepositoryProvider = Provider<ProfileRepository>((ref) {
  final db = ref.watch(firestoreProvider);
  return db == null
      ? MemoryProfileRepository()
      : FirestoreProfileRepository(db);
});

/// The signed-in shopper's profile, or null when no one is signed in.
final profileProvider = StreamProvider<Profile?>((ref) {
  final uid = ref.watch(currentUserProvider.select((u) => u.value?.uid));
  if (uid == null) return Stream.value(null);
  return ref.watch(profileRepositoryProvider).watch(uid);
});

/// The shops the signed-in person runs: they're a shop owner if any.
final ownedShopsProvider = Provider<List<Shop>>((ref) {
  final uid = ref.watch(currentUserProvider.select((u) => u.value?.uid));
  final shops = ref.watch(shopsProvider).value ?? const <Shop>[];
  if (uid == null) return const [];
  return [
    for (final s in shops)
      if (s.ownerUid == uid) s,
  ];
});

final accountServiceProvider = Provider<AccountService>(
  (ref) => AccountService(
    auth: ref.watch(authRepositoryProvider),
    profiles: ref.watch(profileRepositoryProvider),
    memoryCart: ref.watch(memoryCartProvider),
    db: ref.watch(firestoreProvider),
    push: ref.watch(pushServiceProvider),
  ),
);

/// What happens around signing in and out, beyond the sign-in itself.
class AccountService {
  AccountService({
    required this.auth,
    required this.profiles,
    required this.memoryCart,
    required this.db,
    this.push,
  });

  final AuthRepository auth;
  final ProfileRepository profiles;
  final MemoryCartRepository memoryCart;
  final FirebaseFirestore? db;

  /// Push notifications, where there are any.
  final PushService? push;

  /// Signs in with Google, then [afterSignIn].
  Future<void> signInWithGoogle() async {
    await auth.signInWithGoogle();
    await afterSignIn();
  }

  /// Texts a code to [phone]. Returns the ID to confirm it with, or null when
  /// the phone confirmed it by itself and they're signed in.
  Future<String?> sendCode(String phone) async {
    final id = await auth.sendCode(phone);
    if (id == null) await afterSignIn();
    return id;
  }

  /// Signs in with the texted code, then [afterSignIn].
  Future<void> confirmCode(String verificationId, String code) async {
    await auth.confirmCode(verificationId, code);
    await afterSignIn();
  }

  /// After a sign-in: what was put in the cart while signed out moves to their
  /// own cart, and a new profile starts with the name or number sign-in gave.
  Future<void> afterSignIn() async {
    final user = auth.currentUser;
    if (user == null) return;
    final db = this.db;
    if (db != null) {
      final lines = memoryCart.current;
      if (lines.isNotEmpty) {
        final saved = FirestoreCartRepository(db, user.uid);
        final existing = await saved.lines().first;
        final otherShop =
            existing.isNotEmpty && existing.first.shopId != lines.first.shopId;
        if (otherShop) {
          await saved.clear(); // the newer cart wins: one shop at a time
        }
        for (final line in lines) {
          await saved.setQty(
            itemId: line.itemId,
            shopId: line.shopId,
            qty: line.qty,
          );
        }
        await memoryCart.clear();
      }
    }
    final profile = await profiles.read(user.uid);
    if (profile.isEmpty && (user.name.isNotEmpty || user.phone.isNotEmpty)) {
      await profiles.save(
        user.uid,
        Profile(name: user.name, phone: user.phone),
      );
    }
  }

  /// Signs out. First this phone stops getting their order notifications.
  Future<void> signOut() async {
    await push?.forget();
    await auth.signOut();
  }

  /// Deletes everything kept about them, then the sign-in itself: the cart,
  /// their phones' notification tokens, the profile, then the account. Orders they placed stay with the shop,
  /// which needs them for its records; they hold no name or address.
  Future<void> deleteAccount(CartRepository cart) async {
    final user = auth.currentUser;
    if (user == null) return;
    await cart.clear();
    await push?.forgetAll(user.uid);
    await profiles.delete(user.uid);
    await auth.deleteUser();
  }
}
