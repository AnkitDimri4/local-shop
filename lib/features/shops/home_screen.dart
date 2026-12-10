import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'shops_provider.dart';

/// The first screen: the shops near the shopper, or a note while there are none.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Local Shop')),
      body: shops.isEmpty
          ? const _NoShopsYet()
          : ListView.separated(
              itemCount: shops.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final shop = shops[index];
                return ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: Text(shop.name),
                  subtitle: Text(shop.area),
                );
              },
            ),
    );
  }
}

class _NoShopsYet extends StatelessWidget {
  const _NoShopsYet();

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
            Text('No shops near you yet', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Shops in Dehradun will show here soon.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
