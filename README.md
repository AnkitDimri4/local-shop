# Local Shop

Order from the shops near you in Dehradun and pay by UPI. Shop owners see and update orders on a laptop.

Built with **Flutter** (Android, iOS, macOS, Windows and web from one codebase) and **Firebase**.
Work in progress: what's next is in the project plan below.

## Run it

Flutter 3.50.2 (Dart 3.14):

```sh
flutter pub get
flutter run          # on a connected phone, an emulator, or -d chrome / -d macos
flutter test         # widget and unit tests
flutter analyze      # strict lints; CI fails on any issue
```

## How it's organised

```
lib/
  main.dart            starts the app inside Riverpod's ProviderScope
  app.dart             the app: light and dark themes, the home screen
  core/                shared pieces (theme now; Firebase setup later)
  features/
    shops/             shops near you (the home screen)
```

Each feature gets its own folder as it's built: `auth/` (sign-in), `cart/`, `orders/` (checkout and status).

- **State:** Riverpod throughout. Screens read providers; tests override them with their own data.
- **One feature, one folder:** its screens, providers and models together.
- **CI** (GitHub Actions) on every pull request: format, analyze, tests, and an Android debug build.

## The plan

1. Design and setup: screens in Figma, this skeleton, Firebase.
2. The shop works: sign-in, catalogue and cart with Firestore security rules, UPI checkout with Razorpay.
3. The extras: the shop owner's desktop app, push notifications, an A/B test on checkout, an SEO page per shop.
4. Ship it: Play Store internal testing.

## Licence

MIT
