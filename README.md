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
| `flutter run --dart-define=EMULATOR=true` | The local emulators (below): Firestore and Authentication |
| `flutter run --dart-define=FIRESTORE=true` | The real Firestore, once the Firebase project's config is added |

## Signing in

Shoppers and shop owners sign in the same way, from the person icon on the home screen:

- **Google**, or
- **a mobile number** (+91) and a 6-digit code sent by text message. Android often reads the code by itself.

Signing in is optional for browsing. Once signed in:

- **The cart** lives in Firestore, so it survives a restart and is the same on every device. Whatever was in the cart before signing in moves into it.
- **A profile** holds their name, mobile number and an address for deliveries, and nothing else.
- **A shop owner** is anyone whose sign-in runs a shop (`shops/{id}.ownerUid`). They see "Run <shop>" on their account, and a shop icon on the home screen, both opening the shop owner's dashboard (below).
- **Sign out** and **Delete my account** are on the same screen. Deleting removes the cart, the profile and the sign-in; orders stay with the shop for its records.

Without Firebase (the seed-file build), sign-in is a clearly labelled **demo**: Google signs in a demo shopper, and any mobile number takes the code `123456`.

**Firebase setup this needs** (FIL-147): in the Firebase console, turn on the Google and Phone sign-in providers. Add the Android app's SHA-1 and SHA-256 fingerprints (Google sign-in and phone codes need them), and the iOS app's reversed client ID as a URL scheme. Phone sign-in works on Android and iOS; on the web, use Google.

## Checkout and orders

The cart's **Pay** button runs the checkout. The prices, the payment and the order's status are all decided by Cloud Functions (`functions/`), never by the app:

1. **`createOrder`** reads the shopper's cart on the server, checks it's one open shop with everything in stock, prices it from the catalogue, saves the order (`awaiting_payment`) and creates a Razorpay order for that total.
2. The app opens **Razorpay's checkout** (UPI, cards, net banking) for that Razorpay order.
3. **`verifyPayment`** checks Razorpay's signature for this shopper's order, and **`razorpayWebhook`** checks the webhook's signature. Whichever arrives first marks the order paid, takes the stock and empties the cart; the second changes nothing. If an item ran out meanwhile, the order is cancelled and refunded in full.
4. **`updateOrderStatus`** moves it on: the shop's owner accepts it, marks it ready, then collected. The shopper can cancel until the shop accepts it, and the shop until it's ready. A paid order that's cancelled is refunded in full.

| Status | Means |
|---|---|
| Waiting for payment | Placed from the cart, not paid yet |
| Placed | Paid, waiting for the shop |
| Accepted by the shop | The shop is getting it ready |
| Ready to collect | At the shop |
| Collected | Done |
| Cancelled | By the shopper, the shop, or because something ran out; refunded if paid |

Without Firebase, checkout is a demo: the order is placed and "paid" at once, in memory. Paying works in the Android and iPhone apps; on the web, the button says so.

**Setup this needs** (FIL-147): Razorpay test-mode keys, kept in Firebase's secret manager and never in code:

```sh
firebase functions:secrets:set RAZORPAY_KEY_ID
firebase functions:secrets:set RAZORPAY_KEY_SECRET
firebase functions:secrets:set RAZORPAY_WEBHOOK_SECRET
firebase deploy --only functions,firestore:rules
```

Then in Razorpay's dashboard, add a webhook for `payment.captured` pointing at the `razorpayWebhook` function's URL, with the same webhook secret. The functions run in Mumbai (`asia-south1`).

The functions' tests run on the Firestore emulator with Razorpay stood in:

```sh
cd functions
npm ci
npm test
```

## The checkout A/B test

**What's tested:** the wording of the checkout button. Does "Place order · ₹90" get more people to finish paying than "Pay ₹90 with UPI"? The first says what happens; the second, how they'll pay.

**How:**
- **Firebase A/B Testing** gives each phone one version, at random, through the Remote Config key `checkout_button`: `pay_with_upi` (the control) or `place_order`. The app fetches it at launch. Offline, or with any other value, it shows the control.
- **Analytics records three steps**, as Google Analytics' standard events:

  | Event | When | Means |
  |---|---|---|
  | `begin_checkout` | The cart opens with something in it | Checkout opened |
  | `add_payment_info` | They tap the button | Payment started |
  | `purchase` | The order is placed and paid | Payment done: **the experiment's goal** |

  Each carries the shop's ID and the amount in rupees, and `purchase` has the order's ID. None carries a name, phone number or what's in the cart.
- Without Firebase (the demo), the button shows the control and nothing is sent. To see the other version, build with `--dart-define=CHECKOUT_BUTTON=place_order`.

**Setting it up** (once FIL-147 has made the Firebase project):
1. Remote Config: add the parameter `checkout_button`, with the default `pay_with_upi`.
2. A/B Testing, then Create experiment, then Remote Config. Target the Android app, with 100% of users and two variants, both at 50%:
   - Baseline: `checkout_button` = `pay_with_upi`;
   - Variant A: `checkout_button` = `place_order`.
3. Goal: **`purchase`**. Add `begin_checkout` and `add_payment_info` as extra metrics, so a drop shows at which step it happened.
4. Start it. To try a version on your own phone first, add the phone as one of the experiment's test devices, by its Firebase Installation ID.

**Reading the result:** A/B Testing shows each version's share of users who reached `purchase`, and how likely it is that one beats the other. Wait until it names a leader; with few users, that can take weeks. With only a handful of test users, the difference is noise: report it as "no clear winner yet", not as a result. Then roll out the winner from the experiment's page; Remote Config's default becomes its value.

**Privacy:** Analytics collects the events above plus Google's standard device data. Say so in the Play Store's Data safety form (FIL-156), and in the app's privacy page.

## Notifications

A push tells each side what it needs to know, sent by the `orderPush` Cloud Function whenever an order changes:

| When | Who hears | What it says |
|---|---|---|
| A paid order arrives | The shop's owner | "New order #A7K2Q9: ₹255", and what's in it |
| The shop accepts it | The shopper | "Doon Bakery accepted your order" |
| It's ready | The shopper | "Your order is ready to collect" |
| The shop cancels it, or an item ran out as they paid | The shopper | That it's cancelled, and that their payment is refunded |
| The shopper cancels it | The shop's owner | "Order #A7K2Q9 was cancelled" |

- **Asking at the right moment:** never when the app opens. A shopper is asked right after their first order; an owner when they first open their shop's dashboard. If they say no, they aren't asked again.
- **Tapping a push opens that order:** the shopper's orders with it picked out, or the owner's dashboard with it selected. This works whether the app was closed or in the background.
- **Each phone is saved by its Firebase Installation ID** under the person's account, only while they're signed in. Signing out removes it; deleting the account removes all their phones. IDs that Firebase reports as gone are deleted when a push to them fails.
- Phones (Android, iPhone) and the Mac get pushes. Windows has no Cloud Messaging in Flutter, so the owner's app there relies on its sound while open. With the app open, a push isn't shown: the screen already updates live.

**Setup this needs** (FIL-147):
- Turn on Cloud Messaging in the Firebase project. Deploy with `firebase deploy --only functions,firestore:rules`.
- Firestore's location must be Mumbai (`asia-south1`), the same as the `orderPush` trigger. If the database is elsewhere, change the trigger's region in `functions/src/index.js` to match.
- For iPhone and Mac, upload an APNs key to Firebase and turn on Push Notifications in Xcode. Android needs nothing more.

## A web page for each shop

Each shop has a public page that search engines can find: its name, area, opening hours, address and popular items, with a link to order in the app. The pages are plain HTML, built ahead of time in `site/`. They load fast on a phone, and search engines read them in full, unlike the Flutter web app.

```sh
cd site
npm test          # the pages' checks
npm run build     # into site/dist/: a page per open shop, an index, sitemap.xml, robots.txt
npm run cards     # redraws the preview pictures in site/cards/ (needs Playwright); commit them
firebase deploy --only hosting
```

- **Each page has** a title and description sized for Google, a canonical address, and an Open Graph preview card (`card.jpg`). Its structured data is schema.org's `LocalBusiness` type (GroceryStore, Bakery or Pharmacy), with the address, opening hours and the popular items' prices.
- **The data** comes from `assets/seed/shops.json`: each shop's `about`, `address`, `hours` and `popular` item IDs. A shop with `"open": false` isn't published. The build refuses a shop with no address or with hours it can't read.
- **The seed shops are made up.** Put real shops in before deploying, so no made-up business reaches Google.
- **Lighthouse on a phone** (30 December, built locally): performance 97–100, accessibility 100, best practices 100, SEO 100 on all four pages.

**Setup this needs** (FIL-147): set `baseUrl` in `site/site.json` to the Firebase Hosting address (`https://<project-id>.web.app`, or a custom domain), then deploy. After that, check each page in Google's Rich Results Test and add the site to Search Console with its sitemap.

## Firestore and its security rules

| Path | What | Who reads | Who writes |
|---|---|---|---|
| `shops/{shopId}` | A shop: name, area, kind, owner, open | Anyone | Its owner: name, area and open only. Shops are added by the admin, never from the app |
| `shops/{shopId}/items/{itemId}` | Its catalogue: name, category, price in paise, stock | Anyone | Its owner, with every field checked |
| `carts/{uid}/lines/{itemId}` | A cart line: the shop and how many. **No price** | That shopper | That shopper: items that exist, 1–99, never more than in stock |
| `orders/{orderId}` | An order | Its shopper and the shop's owner | Nobody from the app: Cloud Functions only |
| `users/{uid}` | A profile: name, an Indian mobile number, an address | That person | That person: those three fields only, each checked |
| `users/{uid}/devices/{fid}` | A phone that allowed notifications, by its Firebase Installation ID | That person | That person: the platform and the server's time only |

Anything else is closed. Money is always whole paise; prices are read from the catalogue and checked again on the server at checkout, never trusted from the app.

The rules are in `firestore.rules`, with a test for each one, including what each must refuse, in `firestore-tests/`. They run on Firebase's local emulator (Node 20+ and Java 21+):

```sh
cd firestore-tests
npm ci
npm test             # starts the emulator, runs the tests, stops it
```

To run the app against the emulator with the seed shops loaded:

```sh
npx --prefix firestore-tests firebase emulators:start --only firestore,auth --project demo-local-shop
npm --prefix firestore-tests run seed        # in another terminal
flutter run --dart-define=EMULATOR=true
```

## The shop owner's app

On a Mac or a Windows computer the app opens as the shop owner's app: sign in, and it shows the dashboard of the shop you run. On a phone, owners reach the same dashboard from the shop icon.

```sh
flutter run -d macos            # or -d windows
flutter build windows --release # CI builds this on every change
```

- **Orders, live**, in stages: New, Being made, Ready to collect, then Finished. A new order plays the computer's alert sound and shows a note with its number and total.
- **Buttons on each order** for the moves its stage allows: Accept, Mark ready, Collected, Cancel. Cancel asks first, and says the shopper is refunded in full if they paid. The moves go through the `updateOrderStatus` Cloud Function.
- **Keys** for the selected order (click one to select it; otherwise the oldest new order): **A** accept, **R** ready, **D** collected.
- **The catalogue** beside the orders: change an item's price and how many are in stock. 0 in stock shows it as out of stock to shoppers.
- **Wide or narrow:** at 900 points wide or more, orders and catalogue sit side by side; narrower, they're two tabs.

Without Firebase, the demo has a **"Sign in as Doon Bakery's owner (demo)"** button and two orders waiting, so every part can be tried.

**Signing in on a computer** with the real Firebase: Google works on a Mac. Windows has no Google or phone sign-in in Firebase's Flutter packages yet, so owners on Windows need another way in (a follow-up issue).

## How it's organised

```
lib/
  main.dart            starts the app inside Riverpod's ProviderScope
  app.dart             the app: light and dark themes, the home screen
  core/                shared pieces: the theme, money in paise
  features/
    shops/             shops near you, search, a shop's catalogue
    cart/              the cart: one shop at a time, within stock
    auth/              sign-in (Google, phone), the profile, the account
    orders/            checkout with Razorpay, and the shopper's orders
    owner/             the shop owner's dashboard, and the app's computer home
    push/              notifications: asking, saving the phone, opening a tapped one
    experiment/        the checkout A/B test: Remote Config and Analytics events
site/                  the public page for each shop, built ahead of time for search
assets/seed/           the seed shops
firestore.rules        who can read and change what
firestore-tests/       the rules' tests, on the emulator
functions/             Cloud Functions: checkout, payments, order status, notifications, with tests
```

- **State:** Riverpod throughout. Screens read providers; tests override them with their own data.
- **One feature, one folder:** its screens, providers and models together.
- **Data:** each feature reads through a repository (Firestore, or in memory for the seed file and tests), so screens don't know where data lives.
- **CI** (GitHub Actions) on every pull request: format, analyze, tests, an Android debug build, a Windows build, the Firestore rules tests, and the Cloud Functions tests on the emulator.

## The plan

1. Design and setup: screens in Figma, this skeleton, Firebase.
2. The shop works: sign-in, catalogue and cart with Firestore security rules, UPI checkout with Razorpay.
3. The extras: the shop owner's desktop app, push notifications, an A/B test on checkout, an SEO page per shop.
4. Ship it: Play Store internal testing.

## Licence

MIT
