import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account.dart';
import '../auth/account_screen.dart';
import '../auth/auth.dart';
import '../shops/home_screen.dart';
import '../shops/shops_provider.dart';
import 'owner_dashboard.dart';

/// True on a Mac, Windows or Linux computer: there the app opens as the
/// shop owner's app. Phones and the web open the shopper's app.
bool get isDesktop =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };

/// The owner's app on a computer: sign in, then the dashboard of the shop
/// they run. Someone who runs no shop is told so and can browse instead.
class DesktopHome extends ConsumerWidget {
  const DesktopHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final shops = ref.watch(shopsProvider);
    if (user.isLoading || shops.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (user.value == null) return const _SignedOut();
    final owned = ref.watch(ownedShopsProvider);
    if (owned.isNotEmpty) return OwnerDashboard(shop: owned.first);
    return const _NotAnOwner();
  }
}

class _Centred extends StatelessWidget {
  const _Centred({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Local Shop for shop owners')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: children,
          ),
        ),
      ),
    );
  }
}

class _SignedOut extends ConsumerWidget {
  const _SignedOut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Local Shop for shop owners')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                child: Text(
                  'Sign in with the account your shop is listed under.',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (auth is DemoAuthRepository)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                  child: FilledButton.icon(
                    onPressed: () =>
                        auth.signInAsOwner('owner-doon-bakery', 'Doon Bakery'),
                    icon: const Icon(Icons.storefront_outlined),
                    label: const Text('Sign in as Doon Bakery’s owner (demo)'),
                  ),
                ),
              const Expanded(child: SignInView()),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotAnOwner extends ConsumerWidget {
  const _NotAnOwner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _Centred(
      children: [
        Text(
          'This account doesn’t run a shop yet.',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        const Text(
          'To list your shop, ask us to add it under this account. '
          'Until then you can browse and order like a shopper.',
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const HomeScreen())),
          child: const Text('Browse shops'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => ref.read(accountServiceProvider).signOut(),
          child: const Text('Sign out'),
        ),
      ],
    );
  }
}
