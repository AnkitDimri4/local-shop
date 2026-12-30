import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import 'orders.dart';
import 'orders_providers.dart';

/// The shopper's orders, newest first, updating live as the shop moves them on.
/// A tapped notification opens it at its order, picked out.
class OrdersScreen extends ConsumerWidget {
  const OrdersScreen({super.key, this.openOrderId});

  final String? openOrderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(myOrdersProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Your orders')),
      body: orders.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) =>
            const Center(child: Text('Couldn’t load your orders.')),
        data: (orders) => orders.isEmpty
            ? const Center(child: Text('No orders yet.'))
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: orders.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, i) => _OrderCard(
                  order: orders[i],
                  picked: orders[i].id == openOrderId,
                ),
              ),
      ),
    );
  }
}

class _OrderCard extends ConsumerStatefulWidget {
  const _OrderCard({required this.order, this.picked = false});

  final ShopOrder order;

  /// The order a notification was about: shown picked out, and scrolled to.
  final bool picked;

  @override
  ConsumerState<_OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends ConsumerState<_OrderCard> {
  ShopOrder get order => widget.order;

  @override
  void initState() {
    super.initState();
    if (widget.picked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Scrollable.ensureVisible(context, alignment: 0.1);
      });
    }
  }

  Future<void> _cancel() async {
    final paid = order.payment == 'paid';
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: Text(
          paid
              ? '${order.shopName} won’t make it, and the ${formatPaise(order.totalPaise)} '
                    'you paid goes back to you in full.'
              : '${order.shopName} won’t make it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await ref.read(checkoutServiceProvider)?.cancel(order.id);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t cancel it. Please try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final refund = switch (order.payment) {
      'refunded' => 'Refunded in full',
      'refund_failed' => 'Refund pending: the shop will sort it out',
      _ => null,
    };
    return Card(
      color: widget.picked ? theme.colorScheme.secondaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    order.shopName,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Chip(label: Text(order.status.label)),
              ],
            ),
            const SizedBox(height: 8),
            for (final line in order.lines)
              Text(
                '${line.qty} × ${line.name}',
                style: theme.textTheme.bodyMedium,
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  'Total ${formatPaise(order.totalPaise)}',
                  style: theme.textTheme.titleSmall,
                ),
                const Spacer(),
                if (refund != null)
                  Text(refund, style: theme.textTheme.bodySmall),
              ],
            ),
            if (order.shopperCanCancel) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _cancel,
                  child: const Text('Cancel order'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
