import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/account.dart';

/// Whether this phone may show notifications.
enum PushPermission { notAsked, granted, denied }

/// A push the person tapped: which order to open, and for whom it was meant.
class PushTap {
  const PushTap({
    required this.orderId,
    required this.shopId,
    required this.forOwner,
  });

  final String orderId;
  final String shopId;

  /// True when it went to the shop's owner (a new order), false for the shopper.
  final bool forOwner;

  /// From the push's data, as functions/src/push.js sends it.
  static PushTap? fromData(Map<String, Object?> data) {
    final orderId = data['orderId'];
    if (orderId is! String || orderId.isEmpty) return null;
    final shopId = data['shopId'];
    return PushTap(
      orderId: orderId,
      shopId: shopId is String ? shopId : '',
      forOwner: data['for'] == 'owner',
    );
  }
}

/// The phone's side of push notifications: permission, its ID, taps.
abstract class PushMessaging {
  /// The platform name the security rules accept: android, ios or macos.
  String get platform;

  Future<PushPermission> permission();
  Future<PushPermission> requestPermission();

  /// Registers the phone with Cloud Messaging; its Firebase Installation ID,
  /// which the Cloud Function sends to.
  Future<String?> installationId();

  /// A new ID, should Firebase give the phone one.
  Stream<String> get idChanges;

  /// The push that opened the app from closed, if one did.
  Future<PushTap?> initialTap();

  /// Pushes tapped while the app was running in the background.
  Stream<PushTap> get taps;
}

/// Firebase Cloud Messaging. Android, iOS and macOS only: Windows has none.
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging(this._messaging);

  final FirebaseMessaging _messaging;

  static bool get supported =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS => true,
        _ => false,
      };

  @override
  String get platform => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 'ios',
    TargetPlatform.macOS => 'macos',
    _ => 'android',
  };

  static PushPermission _from(NotificationSettings settings) =>
      switch (settings.authorizationStatus) {
        AuthorizationStatus.authorized ||
        AuthorizationStatus.provisional => PushPermission.granted,
        AuthorizationStatus.notDetermined => PushPermission.notAsked,
        _ => PushPermission.denied,
      };

  @override
  Future<PushPermission> permission() async =>
      _from(await _messaging.getNotificationSettings());

  @override
  Future<PushPermission> requestPermission() async =>
      _from(await _messaging.requestPermission());

  // Sending by Installation ID is turned on in AndroidManifest.xml and the
  // Info.plist files (firebase_messaging_installation_id_enabled)
  @override
  Future<String?> installationId() async {
    final registered = _messaging.onRegistered.first.timeout(
      const Duration(seconds: 30),
    );
    try {
      await _messaging.register();
    } on Object {
      registered.ignore();
      rethrow;
    }
    return registered;
  }

  @override
  Stream<String> get idChanges => _messaging.onRegistered;

  @override
  Future<PushTap?> initialTap() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : PushTap.fromData(message.data);
  }

  @override
  Stream<PushTap> get taps => FirebaseMessaging.onMessageOpenedApp
      .map((m) => PushTap.fromData(m.data))
      .where((t) => t != null)
      .cast<PushTap>();
}

/// Where each person's phones are kept: users/{uid}/devices/{fid}.
abstract class DeviceRepository {
  Future<void> save(String uid, String fid, String platform);
  Future<void> remove(String uid, String fid);

  /// Every phone of theirs, for when they delete their account.
  Future<void> removeAll(String uid);
}

class FirestoreDeviceRepository implements DeviceRepository {
  FirestoreDeviceRepository(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, Object?>> _of(String uid) =>
      _db.collection('users/$uid/devices');

  @override
  Future<void> save(String uid, String fid, String platform) => _of(uid)
      .doc(fid)
      .set({'platform': platform, 'updatedAt': FieldValue.serverTimestamp()});

  @override
  Future<void> remove(String uid, String fid) => _of(uid).doc(fid).delete();

  @override
  Future<void> removeAll(String uid) async {
    final phones = await _of(uid).get();
    for (final phone in phones.docs) {
      await phone.reference.delete();
    }
  }
}

/// Push notifications for orders: asks at the right moment (after their first
/// order, or when an owner opens their shop), never at launch; keeps this
/// phone saved for notifications while they're signed in, and removes it when they sign
/// out, so a shared phone stops getting someone else's orders.
class PushService {
  PushService({required this.messaging, required this.devices});

  final PushMessaging messaging;
  final DeviceRepository devices;

  String? _uid;
  String? _fid;
  StreamSubscription<String>? _refresh;

  /// Asks for permission if it was never asked, then saves the phone.
  /// Notifications are a nicety: a failure here never stops what they're doing.
  Future<void> ask(String uid) => _quietly(() async {
    if (await messaging.permission() == PushPermission.notAsked) {
      await messaging.requestPermission();
    }
    await _register(uid);
  });

  /// Saves this phone for [uid] if notifications are allowed. Never
  /// asks: for a sign-in, or the app opening when they're signed in.
  Future<void> register(String uid) => _quietly(() => _register(uid));

  Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } on Exception catch (e) {
      debugPrint('Push notifications: $e');
    }
  }

  Future<void> _register(String uid) async {
    if (await messaging.permission() != PushPermission.granted) return;
    final fid = await messaging.installationId();
    if (fid == null) return;
    if (_uid != null && _uid != uid && _fid != null) {
      await devices.remove(_uid!, _fid!);
    }
    await devices.save(uid, fid, messaging.platform);
    _uid = uid;
    _fid = fid;
    _refresh ??= messaging.idChanges.listen(
      (fid) => _quietly(() => _refreshed(fid)),
    );
  }

  Future<void> _refreshed(String fid) async {
    final uid = _uid;
    if (uid == null) return;
    if (_fid != null && _fid != fid) await devices.remove(uid, _fid!);
    await devices.save(uid, fid, messaging.platform);
    _fid = fid;
  }

  /// Before signing out: this phone stops getting their pushes. Offline, the
  /// sign-out goes ahead after a few seconds, and the phone stays saved for
  /// them until Firebase reports its ID gone: a known, rare gap.
  Future<void> forget() async {
    final uid = _uid;
    final fid = _fid;
    _uid = null;
    _fid = null;
    if (uid != null && fid != null) {
      await _quietly(
        () => devices.remove(uid, fid).timeout(const Duration(seconds: 5)),
      );
    }
  }

  void dispose() => _refresh?.cancel();

  /// Before deleting the account: no phone of theirs stays saved.
  Future<void> forgetAll(String uid) async {
    _uid = null;
    _fid = null;
    await devices.removeAll(uid);
  }
}

/// The phone's messaging; null without Firebase or where there's none
/// (Windows). main.dart sets it.
final pushMessagingProvider = Provider<PushMessaging?>((ref) => null);

/// Push notifications, or null where there are none (demo build, Windows).
final pushServiceProvider = Provider<PushService?>((ref) {
  final messaging = ref.watch(pushMessagingProvider);
  final db = ref.watch(firestoreProvider);
  if (messaging == null || db == null) return null;
  final service = PushService(
    messaging: messaging,
    devices: FirestoreDeviceRepository(db),
  );
  ref.onDispose(service.dispose);
  return service;
});
