import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/account.dart';
import '../auth/account_screen.dart';
import '../cart/cart_button.dart';
import '../owner/owner_dashboard.dart';
import 'shop.dart';
import 'shop_screen.dart';
import 'shops_provider.dart';

/// The first screen: the shops near the shopper, with a search.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopsProvider);
    final owned = ref.watch(ownedShopsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Local Shop'),
        actions: [
          if (owned.isNotEmpty)
            IconButton(
              tooltip: 'Your shop',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => OwnerDashboard(shop: owned.first),
                ),
              ),
              icon: const Icon(Icons.storefront_outlined),
            ),
          IconButton(
            tooltip: 'Your account',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AccountScreen()),
            ),
            icon: const Icon(Icons.person_outline),
          ),
          const CartButton(),
        ],
      ),
      body: shops.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => const _Message(
          title: "Couldn't load the shops",
          body: 'Check your connection and try again.',
        ),
        data: (all) {
          if (all.isEmpty) {
            return const _Message(
              title: 'No shops near you yet',
              body: 'Shops in Dehradun will show here soon.',
            );
          }
          final found = all.where((s) => s.matches(_query)).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search shops or areas',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              Expanded(
                child: found.isEmpty
                    ? _Message(
                        title: 'No shops match "${_query.trim()}"',
                        body: 'Try a shop name or an area.',
                      )
                    : ListView.separated(
                        itemCount: found.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) =>
                            _ShopTile(shop: found[index]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ShopTile extends StatelessWidget {
  const _ShopTile({required this.shop});

  final Shop shop;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      shop.kind,
      shop.area,
    ].where((s) => s.isNotEmpty).join(' · ');
    return ListTile(
      leading: const Icon(Icons.storefront_outlined),
      title: Text(shop.name),
      subtitle: Text(shop.open ? subtitle : '$subtitle · Closed now'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => ShopScreen(shop: shop))),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.storefront_outlined,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              body,
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
