import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../shops/shop.dart';
import '../shops/shops_provider.dart';
import 'cart.dart';
import 'cart_controller.dart';

/// The cart: what's in it, from which shop, and the total at today's prices.
class CartScreen extends ConsumerWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(cartLinesProvider).value ?? const <CartLine>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Your cart')),
      body: lines.isEmpty
          ? const Center(child: Text('Your cart is empty.'))
          : _Filled(lines: lines),
    );
  }
}

class _Filled extends ConsumerWidget {
  const _Filled({required this.lines});

  final List<CartLine> lines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shopId = lines.first.shopId;
    final shops = ref.watch(shopsProvider).value ?? const <Shop>[];
    final shopName = shops
        .where((s) => s.id == shopId)
        .map((s) => s.name)
        .firstOrNull;
    final catalogue = ref.watch(itemsProvider(shopId)).value;
    final controller = ref.read(cartControllerProvider);
    if (catalogue == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final byId = {for (final i in catalogue) i.id: i};
    final total = CartController.totalPaise(lines, catalogue);
    final theme = Theme.of(context);

    return Column(
      children: [
        if (shopName != null)
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: Text('From $shopName'),
          ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            children: [
              for (final line in lines)
                _LineTile(
                  line: line,
                  item: byId[line.itemId],
                  onMinus: () =>
                      controller.removeOne(itemId: line.itemId, lines: lines),
                  onRemove: () => controller.remove(line.itemId),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text('Total', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  Text(formatPaise(total), style: theme.textTheme.titleLarge),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Prices are checked again when you pay.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              const FilledButton(
                onPressed: null, // checkout is FIL-151
                child: Text('Checkout coming soon'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({
    required this.line,
    required this.item,
    required this.onMinus,
    required this.onRemove,
  });

  final CartLine line;
  final Item? item;
  final VoidCallback onMinus;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    if (item == null) {
      return ListTile(
        title: const Text('No longer sold'),
        subtitle: const Text('This item left the shop’s catalogue.'),
        trailing: IconButton(
          tooltip: 'Remove it',
          onPressed: onRemove,
          icon: const Icon(Icons.delete_outline),
        ),
      );
    }
    return ListTile(
      title: Text(item.name),
      subtitle: Text(
        '${line.qty} × ${formatPaise(item.pricePaise)} = '
        '${formatPaise(item.pricePaise * line.qty)}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'One fewer ${item.name}',
            onPressed: onMinus,
            icon: const Icon(Icons.remove_circle_outline),
          ),
          IconButton(
            tooltip: 'Remove ${item.name}',
            onPressed: onRemove,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }
}
