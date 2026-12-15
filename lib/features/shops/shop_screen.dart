import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../cart/cart.dart';
import '../cart/cart_button.dart';
import '../cart/cart_controller.dart';
import 'shop.dart';
import 'shops_provider.dart';

/// One shop's catalogue, by category, with a stepper to add to the cart.
class ShopScreen extends ConsumerWidget {
  const ShopScreen({super.key, required this.shop});

  final Shop shop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(itemsProvider(shop.id));
    final lines = ref.watch(cartLinesProvider).value ?? const <CartLine>[];
    return Scaffold(
      appBar: AppBar(title: Text(shop.name), actions: const [CartButton()]),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            const Center(child: Text("Couldn't load this shop's items.")),
        data: (all) {
          if (all.isEmpty) {
            return const Center(child: Text('Nothing here yet.'));
          }
          final rows = <Widget>[];
          String? category;
          for (final item in all) {
            if (item.category != category) {
              category = item.category;
              rows.add(_CategoryHeader(category));
            }
            rows.add(_ItemRow(shop: shop, item: item, lines: lines));
          }
          return ListView(children: rows);
        },
      ),
    );
  }
}

class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Semantics(
        header: true,
        child: Text(
          name,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class _ItemRow extends ConsumerWidget {
  const _ItemRow({required this.shop, required this.item, required this.lines});

  final Shop shop;
  final Item item;
  final List<CartLine> lines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final qty = CartController.qtyOf(item.id, lines);
    final controller = ref.read(cartControllerProvider);
    final price = formatPaise(item.pricePaise);

    Future<void> add() async {
      final result = await controller.add(
        item: item,
        shopId: shop.id,
        lines: lines,
      );
      if (!context.mounted) return;
      switch (result) {
        case AddResult.added:
          break;
        case AddResult.atLimit:
          _say(context, 'That’s all ${shop.name} has of ${item.name}.');
        case AddResult.outOfStock:
          _say(context, '${item.name} is out of stock.');
        case AddResult.otherShop:
          final replace = await _confirmNewCart(context, shop.name);
          if (replace == true) {
            await controller.replaceWith(item: item, shopId: shop.id);
          }
      }
    }

    return ListTile(
      title: Text(item.name),
      subtitle: Text(item.inStock ? price : '$price · Out of stock'),
      enabled: item.inStock || qty > 0,
      trailing: qty == 0
          ? FilledButton.tonal(
              onPressed: item.inStock ? add : null,
              child: Text(item.inStock ? 'Add' : 'Sold out'),
            )
          : _Stepper(
              qty: qty,
              name: item.name,
              onMinus: () =>
                  controller.removeOne(itemId: item.id, lines: lines),
              onPlus: add,
            ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.qty,
    required this.name,
    required this.onMinus,
    required this.onPlus,
  });

  final int qty;
  final String name;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'One fewer $name',
          onPressed: onMinus,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        Text('$qty', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: 'One more $name',
          onPressed: onPlus,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }
}

void _say(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<bool?> _confirmNewCart(BuildContext context, String shopName) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Start a new cart?'),
      content: Text(
        'Your cart has items from another shop. An order comes from one shop, '
        'so adding this empties it and starts a cart from $shopName.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep my cart'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Start new cart'),
        ),
      ],
    ),
  );
}
