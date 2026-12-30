import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/features/auth/account.dart';
import 'package:local_shop/features/auth/auth.dart';
import 'package:local_shop/features/cart/cart.dart';

void main() {
  group('an Indian mobile number', () {
    test('is read with or without +91, 91 or 0, and with spaces', () {
      expect(indianMobile('9876543210'), '+919876543210');
      expect(indianMobile('+91 98765 43210'), '+919876543210');
      expect(indianMobile('919876543210'), '+919876543210');
      expect(indianMobile('09876543210'), '+919876543210');
      expect(indianMobile('(987) 654-3210'), '+919876543210');
    });

    test('is refused when it isn’t one', () {
      expect(indianMobile(''), isNull);
      expect(indianMobile('12345'), isNull);
      expect(indianMobile('5876543210'), isNull); // mobiles start 6–9
      expect(indianMobile('98765432100'), isNull);
      expect(indianMobile('+1 415 555 0100'), isNull);
    });
  });

  group('Firebase sign-in', () {
    test('on a computer, what Firebase can’t do says so', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      String? asked;
      final repo = FirebaseAuthRepository(
        MockFirebaseAuth(),
        googleIdToken: () async => asked = 'id-token',
      );
      await expectLater(
        repo.signInWithGoogle(),
        throwsA(isA<SignInException>()),
      );
      expect(asked, isNull);
      await expectLater(
        repo.sendCode('+919876543210'),
        throwsA(isA<SignInException>()),
      );

      // A Mac has Google, but no codes by text
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await repo.signInWithGoogle();
      expect(asked, 'id-token');
      await expectLater(
        repo.sendCode('+919876543210'),
        throwsA(isA<SignInException>()),
      );
    });

    test('Google: its ID token signs in to Firebase', () async {
      final auth = MockFirebaseAuth(
        mockUser: MockUser(uid: 'g1', displayName: 'Asha Rawat'),
      );
      String? asked;
      final repo = FirebaseAuthRepository(
        auth,
        googleIdToken: () async => asked = 'id-token',
      );
      await repo.signInWithGoogle();
      expect(asked, 'id-token');
      expect(repo.currentUser?.uid, 'g1');
      expect(repo.currentUser?.name, 'Asha Rawat');
    });

    test('Google: no token means a message, not a crash', () async {
      final repo = FirebaseAuthRepository(
        MockFirebaseAuth(),
        googleIdToken: () async => null,
      );
      expect(
        repo.signInWithGoogle(),
        throwsA(
          isA<SignInException>().having(
            (e) => e.message,
            'message',
            contains('Google'),
          ),
        ),
      );
    });

    test('phone: a code is sent, then confirming it signs in', () async {
      final auth = MockFirebaseAuth(
        mockUser: MockUser(uid: 'p1', phoneNumber: '+919876543210'),
      );
      final repo = FirebaseAuthRepository(
        auth,
        googleIdToken: () async => null,
      );
      final id = await repo.sendCode('+919876543210');
      expect(id, isNotNull);
      await repo.confirmCode(id!, '123456');
      expect(repo.currentUser?.phone, '+919876543210');
    });

    test(
      'signing out and deleting the sign-in leave no one signed in',
      () async {
        final auth = MockFirebaseAuth(
          signedIn: true,
          mockUser: MockUser(uid: 'u1'),
        );
        final repo = FirebaseAuthRepository(
          auth,
          googleIdToken: () async => null,
        );
        expect(repo.currentUser?.uid, 'u1');
        await repo.signOut();
        expect(repo.currentUser, isNull);
      },
    );
  });

  group('demo sign-in (no Firebase)', () {
    test('takes only the demo code', () async {
      final repo = DemoAuthRepository();
      final id = await repo.sendCode('+919876543210');
      expect(repo.confirmCode(id!, '000000'), throwsA(isA<SignInException>()));
      await repo.confirmCode(id, DemoAuthRepository.demoCode);
      expect(repo.currentUser?.phone, '+919876543210');
    });
  });

  group('the account', () {
    late FakeFirebaseFirestore db;
    late DemoAuthRepository auth;
    late MemoryCartRepository memoryCart;
    late FirestoreProfileRepository profiles;
    late AccountService account;

    setUp(() {
      db = FakeFirebaseFirestore();
      auth = DemoAuthRepository();
      memoryCart = MemoryCartRepository();
      profiles = FirestoreProfileRepository(db);
      account = AccountService(
        auth: auth,
        profiles: profiles,
        memoryCart: memoryCart,
        db: db,
      );
    });

    test(
      'what was in the cart before signing in moves to their own cart',
      () async {
        await memoryCart.setQty(itemId: 'bread', shopId: 'doon', qty: 2);
        await auth.signInWithGoogle();
        await account.afterSignIn();

        final saved = await db.doc('carts/demo-google/lines/bread').get();
        expect(saved.data(), {'shopId': 'doon', 'qty': 2});
        expect(await memoryCart.lines().first, isEmpty);
      },
    );

    test('a saved cart from another shop gives way to the newer one', () async {
      await db.doc('carts/demo-google/lines/sugar').set({
        'shopId': 'sharma',
        'qty': 1,
      });
      await memoryCart.setQty(itemId: 'bread', shopId: 'doon', qty: 1);
      await auth.signInWithGoogle();
      await account.afterSignIn();

      final lines = await db.collection('carts/demo-google/lines').get();
      expect(lines.docs.map((d) => d.id), ['bread']);
    });

    test(
      'a new profile starts with the name or number the sign-in gave',
      () async {
        final id = await auth.sendCode('+919876543210');
        await auth.confirmCode(id!, DemoAuthRepository.demoCode);
        await account.afterSignIn();
        final profile = await profiles.watch('demo-+919876543210').first;
        expect(profile.phone, '+919876543210');
      },
    );

    test('an existing profile is left as it is', () async {
      await profiles.save(
        'demo-google',
        const Profile(name: 'Asha', address: 'Rajpur Road'),
      );
      await auth.signInWithGoogle();
      await account.afterSignIn();
      final profile = await profiles.watch('demo-google').first;
      expect(profile.name, 'Asha');
      expect(profile.address, 'Rajpur Road');
    });

    test(
      'deleting the account removes the cart, the profile, then the sign-in',
      () async {
        await auth.signInWithGoogle();
        final cart = FirestoreCartRepository(db, 'demo-google');
        await cart.setQty(itemId: 'bread', shopId: 'doon', qty: 1);
        await profiles.save('demo-google', const Profile(name: 'Asha'));

        await account.deleteAccount(cart);
        expect((await db.doc('users/demo-google').get()).exists, isFalse);
        expect(
          (await db.collection('carts/demo-google/lines').get()).docs,
          isEmpty,
        );
        expect(auth.currentUser, isNull);
      },
    );
  });
}
