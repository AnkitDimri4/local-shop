import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';

/// The checkout button's wording: the A/B test (FIL-154). Firebase A/B
/// Testing gives each phone one version through Remote Config's
/// `checkout_button` key, and compares how many in each finish paying.
enum CheckoutButton {
  /// "Pay ₹90 with UPI": the control, and what everyone sees without Firebase.
  payWithUpi('pay_with_upi'),

  /// "Place order · ₹90": says what happens, not how.
  placeOrder('place_order');

  const CheckoutButton(this.code);

  /// Remote Config's value for it.
  final String code;

  /// An unknown value (a typo in the console) falls back to the control.
  static CheckoutButton from(String? code) => values.firstWhere(
    (v) => v.code == code,
    orElse: () => CheckoutButton.payWithUpi,
  );

  String label(int totalPaise) => switch (this) {
    CheckoutButton.payWithUpi => 'Pay ${formatPaise(totalPaise)} with UPI',
    CheckoutButton.placeOrder => 'Place order · ${formatPaise(totalPaise)}',
  };
}

const checkoutButtonKey = 'checkout_button';

/// Remote Config and Analytics run on phones and the Mac, not Windows.
bool get experimentsSupported =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => true,
      _ => false,
    };

/// Remote Config: which version of the button this phone shows.
abstract class Experiments {
  CheckoutButton get checkoutButton;
}

/// Firebase Remote Config. [start] fetches and activates at launch, in the
/// background, so a phone joins the test in its first session. Until then (or
/// offline), the button shows the control. The cart is a few taps away from
/// launch, so the wording is settled by the time anyone sees it.
class FirebaseExperiments implements Experiments {
  FirebaseExperiments(this._config);

  final FirebaseRemoteConfig _config;

  Future<void> start() async {
    try {
      await _config.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 10),
          minimumFetchInterval: const Duration(hours: 1),
        ),
      );
      await _config.setDefaults({
        checkoutButtonKey: CheckoutButton.payWithUpi.code,
      });
      await _config.fetchAndActivate();
    } on Exception catch (e) {
      debugPrint('Remote Config: $e'); // the defaults stand
    }
  }

  @override
  CheckoutButton get checkoutButton =>
      CheckoutButton.from(_config.getString(checkoutButtonKey));
}

/// Without Firebase: the control, or the version set when the app is built
/// (`--dart-define=CHECKOUT_BUTTON=place_order`), to try both by hand.
class FixedExperiments implements Experiments {
  const FixedExperiments([this.checkoutButton = CheckoutButton.payWithUpi]);

  @override
  final CheckoutButton checkoutButton;
}

/// The checkout's three steps, as Google Analytics' standard events, so its
/// funnel and A/B Testing read them without setup:
///   begin_checkout    the cart was opened with something to pay for
///   add_payment_info  they tapped the button: payment started
///   purchase          the order is placed and paid: payment done (the goal)
/// Each carries the value in rupees; none carries who they are or what's in
/// the cart.
abstract class Analytics {
  Future<void> checkoutOpened({
    required String shopId,
    required int totalPaise,
  });
  Future<void> paymentStarted({
    required String shopId,
    required int totalPaise,
  });
  Future<void> paymentDone({
    required String shopId,
    required String orderId,
    required int totalPaise,
  });
}

class FirebaseAnalyticsEvents implements Analytics {
  FirebaseAnalyticsEvents(this._analytics);

  final FirebaseAnalytics _analytics;

  static double _rupees(int paise) => paise / 100;

  Future<void> _quietly(Future<void> Function() log) async {
    try {
      await log();
    } on Exception catch (e) {
      debugPrint('Analytics: $e');
    }
  }

  @override
  Future<void> checkoutOpened({
    required String shopId,
    required int totalPaise,
  }) => _quietly(
    () => _analytics.logBeginCheckout(
      value: _rupees(totalPaise),
      currency: 'INR',
      parameters: {'shop_id': shopId},
    ),
  );

  @override
  Future<void> paymentStarted({
    required String shopId,
    required int totalPaise,
  }) => _quietly(
    () => _analytics.logAddPaymentInfo(
      value: _rupees(totalPaise),
      currency: 'INR',
      paymentType: 'upi',
      parameters: {'shop_id': shopId},
    ),
  );

  @override
  Future<void> paymentDone({
    required String shopId,
    required String orderId,
    required int totalPaise,
  }) => _quietly(
    () => _analytics.logPurchase(
      value: _rupees(totalPaise),
      currency: 'INR',
      transactionId: orderId,
      parameters: {'shop_id': shopId},
    ),
  );
}

/// Records the events in memory: the demo build (nothing leaves the phone)
/// and tests.
class MemoryAnalytics implements Analytics {
  final events = <(String, Map<String, Object>)>[];

  @override
  Future<void> checkoutOpened({
    required String shopId,
    required int totalPaise,
  }) async =>
      events.add(('begin_checkout', {'shop_id': shopId, 'value': totalPaise}));

  @override
  Future<void> paymentStarted({
    required String shopId,
    required int totalPaise,
  }) async => events.add((
    'add_payment_info',
    {'shop_id': shopId, 'value': totalPaise},
  ));

  @override
  Future<void> paymentDone({
    required String shopId,
    required String orderId,
    required int totalPaise,
  }) async => events.add((
    'purchase',
    {'shop_id': shopId, 'order_id': orderId, 'value': totalPaise},
  ));
}

/// main.dart sets Firebase's; without it, the control and no tracking.
final experimentsProvider = Provider<Experiments>(
  (ref) => FixedExperiments(
    CheckoutButton.from(const String.fromEnvironment('CHECKOUT_BUTTON')),
  ),
);

final analyticsProvider = Provider<Analytics>((ref) => MemoryAnalytics());
