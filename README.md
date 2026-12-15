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

Where the shops come from is chosen when the app is built:

| Build | Shops from |
|---|---|
| `flutter run` | The seed file, `assets/seed/shops.json`: three made-up Dehradun shops, 20 items each. No Firebase needed |
| `flutter run --dart-define=EMULATOR=true` | Firestore's local emulator (below) |
| `flutter run --dart-define=FIRESTORE=true` | The real Firestore, once the Firebase project's config is added |

Until sign-in comes in, the cart is kept in memory. Once a shopper signs in, it lives in Firestore, so it survives a restart and is the same on every device.

## Firestore and its security rules

| Path | What | Who reads | Who writes |
|---|---|---|---|
| `shops/{shopId}` | A shop: name, area, kind, owner, open | Anyone | Its owner: name, area and open only. Shops are added by the admin, never from the app |
| `shops/{shopId}/items/{itemId}` | Its catalogue: name, category, price in paise, stock | Anyone | Its owner, with every field checked |
| `carts/{uid}/lines/{itemId}` | A cart line: the shop and how many. **No price** | That shopper | That shopper: items that exist, 1–99, never more than in stock |
| `orders/{orderId}` | An order | Its shopper and the shop's owner | Nobody from the app: Cloud Functions only |

Anything else is closed. Money is always whole paise; prices are read from the catalogue and checked again on the server at checkout, never trusted from the app.

The rules are in `firestore.rules`, with a test for each one, including what each must refuse, in `firestore-tests/`. They run on Firebase's local emulator (Node 20+ and Java 21+):

```sh
cd firestore-tests
npm ci
npm test             # starts the emulator, runs the tests, stops it
```

To run the app against the emulator with the seed shops loaded:

```sh
npx --prefix firestore-tests firebase emulators:start --only firestore --project demo-local-shop
npm --prefix firestore-tests run seed        # in another terminal
flutter run --dart-define=EMULATOR=true
```

## How it's organised

```
lib/
  main.dart            starts the app inside Riverpod's ProviderScope
  app.dart             the app: light and dark themes, the home screen
  core/                shared pieces: the theme, money in paise
  features/
    shops/             shops near you, search, a shop's catalogue
    cart/              the cart: one shop at a time, within stock
assets/seed/           the seed shops
firestore.rules        who can read and change what
firestore-tests/       the rules' tests, on the emulator
```

Each feature gets its own folder as it's built: `auth/` (sign-in) and `orders/` (checkout and status) come next.

- **State:** Riverpod throughout. Screens read providers; tests override them with their own data.
- **One feature, one folder:** its screens, providers and models together.
- **Data:** each feature reads through a repository (Firestore, or in memory for the seed file and tests), so screens don't know where data lives.
- **CI** (GitHub Actions) on every pull request: format, analyze, tests, an Android debug build, and the Firestore rules tests on the emulator.

## The plan

1. Design and setup: screens in Figma, this skeleton, Firebase.
2. The shop works: sign-in, catalogue and cart with Firestore security rules, UPI checkout with Razorpay.
3. The extras: the shop owner's desktop app, push notifications, an A/B test on checkout, an SEO page per shop.
4. Ship it: Play Store internal testing.

## Licence

MIT
