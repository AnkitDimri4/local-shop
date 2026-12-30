import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Who is signed in.
class AppUser {
  const AppUser({required this.uid, this.name = '', this.phone = ''});

  final String uid;

  /// From Google, or empty for a phone sign-in until the profile has one.
  final String name;

  /// In E.164 form (+919876543210) for a phone sign-in, else empty.
  final String phone;
}

/// A sign-in failed in a way the shopper can act on; [message] says how.
class SignInException implements Exception {
  const SignInException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What the shopper fills in on their profile. Nothing else about them is kept.
class Profile {
  const Profile({this.name = '', this.phone = '', this.address = ''});

  factory Profile.fromMap(Map<String, Object?>? data) {
    return Profile(
      name: data?['name'] as String? ?? '',
      phone: data?['phone'] as String? ?? '',
      address: data?['address'] as String? ?? '',
    );
  }

  final String name;
  final String phone;

  /// Where orders go, in their own words.
  final String address;

  Map<String, Object?> toMap() => {
    'name': name,
    'phone': phone,
    'address': address,
  };

  bool get isEmpty => name.isEmpty && phone.isEmpty && address.isEmpty;
}

/// Turns what a shopper typed into E.164 (+91…), or null if it isn't an Indian
/// mobile number: 10 digits starting 6–9, with or without +91, 91 or 0.
String? indianMobile(String typed) {
  var digits = typed.replaceAll(RegExp(r'[\s\-()]'), '');
  if (digits.startsWith('+91')) {
    digits = digits.substring(3);
  } else if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  } else if (digits.length == 11 && digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  return RegExp(r'^[6-9]\d{9}$').hasMatch(digits) ? '+91$digits' : null;
}

/// Signing in and out, and the account itself.
abstract interface class AuthRepository {
  /// The signed-in user, or null, updating live.
  Stream<AppUser?> user();

  AppUser? get currentUser;

  Future<void> signInWithGoogle();

  /// Texts a code to [phone] (E.164). Returns the ID to confirm it with, or
  /// null when the phone confirmed it by itself (Android) and they're in.
  Future<String?> sendCode(String phone);

  Future<void> confirmCode(String verificationId, String code);

  Future<void> signOut();

  /// Deletes the sign-in itself. Their data goes first (see AccountService).
  Future<void> deleteUser();
}

/// Firebase Authentication: Google, and phone numbers by text message.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository(
    this._auth, {
    Future<String?> Function()? googleIdToken,
  }) : _googleIdToken = googleIdToken ?? _nativeGoogleIdToken;

  final FirebaseAuth _auth;

  /// Google's ID token from the phone's Google sign-in; swapped in tests.
  final Future<String?> Function() _googleIdToken;

  static bool _googleReady = false;

  static Future<String?> _nativeGoogleIdToken() async {
    final google = GoogleSignIn.instance;
    if (!_googleReady) {
      await google.initialize();
      _googleReady = true;
    }
    final account = await google.authenticate();
    return account.authentication.idToken;
  }

  static AppUser? _toAppUser(User? user) => user == null
      ? null
      : AppUser(
          uid: user.uid,
          name: user.displayName ?? '',
          phone: user.phoneNumber ?? '',
        );

  @override
  Stream<AppUser?> user() => _auth.authStateChanges().map(_toAppUser);

  @override
  AppUser? get currentUser => _toAppUser(_auth.currentUser);

  @override
  Future<void> signInWithGoogle() async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      throw const SignInException(
        'Google sign-in isn’t available on this computer yet.',
      );
    }
    try {
      if (kIsWeb) {
        await _auth.signInWithPopup(GoogleAuthProvider());
        return;
      }
      final idToken = await _googleIdToken();
      if (idToken == null) {
        throw const SignInException(
          'Google didn’t sign you in. Please try again.',
        );
      }
      await _auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: idToken),
      );
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const SignInException('Sign-in was cancelled.');
      }
      throw const SignInException(
        'Google didn’t sign you in. Please try again.',
      );
    } on FirebaseAuthException catch (e) {
      throw SignInException(_message(e));
    }
  }

  @override
  Future<String?> sendCode(String phone) {
    // Firebase sends codes to phones and browsers only, not computer apps
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      return Future.error(
        const SignInException(
          'Sign in with a code works in the phone app, not on a computer.',
        ),
      );
    }
    final done = Completer<String?>();
    _auth
        .verifyPhoneNumber(
          phoneNumber: phone,
          timeout: const Duration(seconds: 60),
          verificationCompleted: (credential) async {
            // Android read the text by itself: sign straight in
            try {
              await _auth.signInWithCredential(credential);
              if (!done.isCompleted) done.complete(null);
            } on FirebaseAuthException catch (e) {
              if (!done.isCompleted) {
                done.completeError(SignInException(_message(e)));
              }
            }
          },
          verificationFailed: (e) {
            if (!done.isCompleted) {
              done.completeError(SignInException(_message(e)));
            }
          },
          codeSent: (verificationId, _) {
            if (!done.isCompleted) done.complete(verificationId);
          },
          codeAutoRetrievalTimeout: (_) {},
        )
        .catchError((Object e) {
          if (!done.isCompleted) {
            done.completeError(
              e is FirebaseAuthException ? SignInException(_message(e)) : e,
            );
          }
        });
    return done.future;
  }

  @override
  Future<void> confirmCode(String verificationId, String code) async {
    try {
      await _auth.signInWithCredential(
        PhoneAuthProvider.credential(
          verificationId: verificationId,
          smsCode: code.trim(),
        ),
      );
    } on FirebaseAuthException catch (e) {
      throw SignInException(_message(e));
    }
  }

  @override
  Future<void> signOut() async {
    if (!kIsWeb && _googleReady) {
      await GoogleSignIn.instance.signOut();
    }
    await _auth.signOut();
  }

  @override
  Future<void> deleteUser() async {
    try {
      await _auth.currentUser?.delete();
    } on FirebaseAuthException catch (e) {
      throw SignInException(_message(e));
    }
  }

  static String _message(FirebaseAuthException e) {
    return switch (e.code) {
      'invalid-phone-number' => 'That phone number doesn’t look right.',
      'invalid-verification-code' =>
        'That code isn’t right. Check the text and try again.',
      'session-expired' ||
      'code-expired' => 'That code has expired. Ask for a new one.',
      'too-many-requests' =>
        'Too many tries. Please wait a while and try again.',
      'network-request-failed' =>
        'No connection. Check your internet and try again.',
      'requires-recent-login' =>
        'For your safety, sign in again, then delete your account.',
      'user-disabled' => 'This account has been turned off.',
      _ => 'Sign-in didn’t work. Please try again.',
    };
  }
}

/// Sign-in without Firebase, for the seed-file build and tests: Google signs in
/// a demo shopper, and any Indian mobile number takes the code 123456.
class DemoAuthRepository implements AuthRepository {
  DemoAuthRepository({AppUser? signedIn}) : _user = signedIn;

  static const demoCode = '123456';

  AppUser? _user;
  final StreamController<AppUser?> _changes = StreamController.broadcast();

  void _set(AppUser? user) {
    _user = user;
    _changes.add(user);
  }

  @override
  Stream<AppUser?> user() {
    return Stream.multi((controller) {
      controller.add(_user);
      final sub = _changes.stream.listen(controller.add);
      controller.onCancel = sub.cancel;
    });
  }

  @override
  AppUser? get currentUser => _user;

  @override
  Future<void> signInWithGoogle() async =>
      _set(const AppUser(uid: 'demo-google', name: 'Demo shopper'));

  @override
  Future<String?> sendCode(String phone) async => 'demo:$phone';

  @override
  Future<void> confirmCode(String verificationId, String code) async {
    if (code.trim() != demoCode) {
      throw const SignInException(
        'That code isn’t right. Check the text and try again.',
      );
    }
    final phone = verificationId.substring('demo:'.length);
    _set(AppUser(uid: 'demo-$phone', phone: phone));
  }

  @override
  Future<void> signOut() async => _set(null);

  /// Demo only: sign in as a seed shop's owner, to try the owner's app.
  Future<void> signInAsOwner(String uid, String name) async =>
      _set(AppUser(uid: uid, name: name));

  @override
  Future<void> deleteUser() async => _set(null);
}

/// The shopper's profile, at `users/{uid}`: only they read or change it.
abstract interface class ProfileRepository {
  Stream<Profile> watch(String uid);

  /// The profile now, once.
  Future<Profile> read(String uid);

  Future<void> save(String uid, Profile profile);

  Future<void> delete(String uid);
}

class FirestoreProfileRepository implements ProfileRepository {
  FirestoreProfileRepository(this._db);

  final FirebaseFirestore _db;

  DocumentReference<Map<String, Object?>> _doc(String uid) =>
      _db.collection('users').doc(uid);

  @override
  Stream<Profile> watch(String uid) =>
      _doc(uid).snapshots().map((d) => Profile.fromMap(d.data()));

  @override
  Future<Profile> read(String uid) async =>
      Profile.fromMap((await _doc(uid).get()).data());

  @override
  Future<void> save(String uid, Profile profile) =>
      _doc(uid).set(profile.toMap());

  @override
  Future<void> delete(String uid) => _doc(uid).delete();
}

class MemoryProfileRepository implements ProfileRepository {
  final Map<String, Profile> _profiles = {};
  final StreamController<String> _changes = StreamController.broadcast();

  @override
  Stream<Profile> watch(String uid) {
    return Stream.multi((controller) {
      controller.add(_profiles[uid] ?? const Profile());
      final sub = _changes.stream
          .where((changed) => changed == uid)
          .listen((_) => controller.add(_profiles[uid] ?? const Profile()));
      controller.onCancel = sub.cancel;
    });
  }

  @override
  Future<Profile> read(String uid) async => _profiles[uid] ?? const Profile();

  @override
  Future<void> save(String uid, Profile profile) async {
    _profiles[uid] = profile;
    _changes.add(uid);
  }

  @override
  Future<void> delete(String uid) async {
    _profiles.remove(uid);
    _changes.add(uid);
  }
}
