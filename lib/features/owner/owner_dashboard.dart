import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../auth/account.dart';
import '../auth/account_screen.dart';
import '../orders/orders.dart';
import '../push/push.dart';
import '../shops/shop.dart';
import '../shops/shops_provider.dart';
import 'owner.dart';

/// Wide enough for orders and catalogue side by side (a laptop window).
const double wideLayout = 900;

/// The shop owner's dashboard: orders by stage, and the catalogue. Made for a
/// laptop: both side by side, and keys for the selected order (A accept,
/// R ready, D collected). A new order plays the computer's alert sound.
class OwnerDashboard extends ConsumerStatefulWidget {
  const OwnerDashboard({super.key, required this.shop, this.openOrderId});

  final Shop shop;

  /// The order to pick first: the one a tapped notification was about.
  final String? openOrderId;

  @override
  ConsumerState<OwnerDashboard> createState() => _OwnerDashboardState();
}

class _OwnerDashboardState extends ConsumerState<OwnerDashboard> {
  late String? _selected = widget.openOrderId;

  @override
  void initState() {
    super.initState();
    // Opening their shop is when an owner wants to hear of new orders: ask
    // then (once), not when the app starts
    final uid = ref.read(currentUserProvider).value?.uid;
    final push = ref.read(pushServiceProvider);
    if (uid != null && push != null) unawaited(push.ask(uid));
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _move(ShopOrder order, OrderStatus to) async {
    if (!order.ownerMoves.contains(to)) return;
    if (to == OrderStatus.cancelled && !await _confirmCancel(order)) return;
    try {
      await ref.read(orderActionsProvider).move(order.id, to);
    } on OrderActionException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<bool> _confirmCancel(ShopOrder order) async {
    final paid = order.payment == 'paid';
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel order ${shortId(order.id)}?'),
        content: Text(
          paid
              ? 'The shopper gets back the ${formatPaise(order.totalPaise)} '
                    'they paid, in full.'
              : 'The shopper is told it won’t be made.',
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
    return sure ?? false;
  }

  /// The selected order, or the oldest new one, for the keys to act on.
  ShopOrder? _current(List<ShopOrder> orders) {
    final active = orders.where((o) => o.ownerMoves.isNotEmpty).toList();
    return active.where((o) => o.id == _selected).firstOrNull ??
        active.lastWhereOrNull((o) => o.status == OrderStatus.placed) ??
        active.firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final shop = widget.shop;
    final orders = ref.watch(shopOrdersProvider(shop.id));

    // A new order: the alert sound, and a note that says whose
    ref.listen(shopOrdersProvider(shop.id), (previous, next) {
      final before = previous?.value;
      final now = next.value;
      if (before == null || now == null) return;
      final known = {for (final o in before) o.id};
      for (final order in now) {
        if (!known.contains(order.id) && order.status == OrderStatus.placed) {
          ref.read(newOrderAlertProvider)(order);
          _say(
            'New order ${shortId(order.id)}: ${formatPaise(order.totalPaise)}',
          );
        }
      }
    });

    final list = orders.value ?? const <ShopOrder>[];
    final current = _current(list);
    void key(OrderStatus to) {
      if (current != null) _move(current, to);
    }

    final ordersPane = orders.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Couldn’t load the orders.')),
      data: (all) => _OrdersPane(
        orders: all,
        selectedId: current?.id,
        onSelect: (o) => setState(() => _selected = o.id),
        onMove: _move,
      ),
    );
    final cataloguePane = _CataloguePane(shop: shop);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyA): () =>
            key(OrderStatus.accepted),
        const SingleActivator(LogicalKeyboardKey.keyR): () =>
            key(OrderStatus.ready),
        const SingleActivator(LogicalKeyboardKey.keyD): () =>
            key(OrderStatus.collected),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, size) {
            final wide = size.maxWidth >= wideLayout;
            final appBar = AppBar(
              title: Text(shop.name),
              actions: [
                IconButton(
                  tooltip: 'Your account',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AccountScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.person_outline),
                ),
              ],
              bottom: wide
                  ? null
                  : const TabBar(
                      tabs: [
                        Tab(text: 'Orders'),
                        Tab(text: 'Catalogue'),
                      ],
                    ),
            );
            if (wide) {
              return Scaffold(
                appBar: appBar,
                body: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 3, child: ordersPane),
                    const VerticalDivider(width: 1),
                    Expanded(flex: 2, child: cataloguePane),
                  ],
                ),
              );
            }
            return DefaultTabController(
              length: 2,
              child: Scaffold(
                appBar: appBar,
                body: TabBarView(children: [ordersPane, cataloguePane]),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// An order's short reference, as the shop and shopper say it: #A7K2Q9.
String shortId(String id) {
  final tail = id.length > 6 ? id.substring(id.length - 6) : id;
  return '#${tail.toUpperCase()}';
}

String _time(DateTime? at) {
  if (at == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(at.hour)}:${two(at.minute)}';
}

class _OrdersPane extends StatelessWidget {
  const _OrdersPane({
    required this.orders,
    required this.selectedId,
    required this.onSelect,
    required this.onMove,
  });

  final List<ShopOrder> orders;
  final String? selectedId;
  final void Function(ShopOrder) onSelect;
  final Future<void> Function(ShopOrder, OrderStatus) onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Oldest first within a stage: the one waiting longest comes first
    List<ShopOrder> at(OrderStatus s) =>
        orders.where((o) => o.status == s).toList().reversed.toList();
    final finished = orders
        .where(
          (o) =>
              o.status == OrderStatus.collected ||
              o.status == OrderStatus.cancelled,
        )
        .take(20)
        .toList();
    final sections = [
      ('New', at(OrderStatus.placed)),
      ('Being made', at(OrderStatus.accepted)),
      ('Ready to collect', at(OrderStatus.ready)),
    ];
    final empty = sections.every((s) => s.$2.isEmpty);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Keys for the selected order: A accept · R ready · D collected',
          style: theme.textTheme.bodySmall,
        ),
        if (empty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('No orders waiting. New ones show here.'),
            ),
          ),
        for (final (title, list) in sections)
          if (list.isNotEmpty) ...[
            _Heading('$title (${list.length})'),
            for (final order in list)
              _OrderCard(
                order: order,
                selected: order.id == selectedId,
                onTap: () => onSelect(order),
                onMove: (to) => onMove(order, to),
              ),
          ],
        if (finished.isNotEmpty) ...[
          const _Heading('Finished'),
          for (final order in finished)
            _OrderCard(
              order: order,
              selected: false,
              onTap: () {},
              onMove: (_) async {},
            ),
        ],
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.selected,
    required this.onTap,
    required this.onMove,
  });

  final ShopOrder order;
  final bool selected;
  final VoidCallback onTap;
  final Future<void> Function(OrderStatus) onMove;

  static String _action(OrderStatus to) => switch (to) {
    OrderStatus.accepted => 'Accept',
    OrderStatus.ready => 'Mark ready',
    OrderStatus.collected => 'Collected',
    OrderStatus.cancelled => 'Cancel',
    _ => to.label,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final note = switch (order.payment) {
      'refunded' => ' · refunded',
      'refund_failed' => ' · refund failed: check Razorpay',
      'paid' => ' · paid',
      _ => '',
    };
    return Card(
      color: selected ? scheme.secondaryContainer : null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(shortId(order.id), style: theme.textTheme.titleMedium),
                  const SizedBox(width: 8),
                  Text(
                    _time(order.createdAt),
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  Text(
                    '${formatPaise(order.totalPaise)}$note',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final line in order.lines)
                Text('${line.qty} × ${line.name}'),
              if (order.status == OrderStatus.cancelled ||
                  order.status == OrderStatus.collected)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    order.status.label,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (order.ownerMoves.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final to in order.ownerMoves)
                      to == OrderStatus.cancelled
                          ? TextButton(
                              onPressed: () => onMove(to),
                              child: Text(_action(to)),
                            )
                          : FilledButton.tonal(
                              onPressed: () => onMove(to),
                              child: Text(_action(to)),
                            ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The shop's catalogue: each item's price and stock, changed in a dialog.
class _CataloguePane extends ConsumerWidget {
  const _CataloguePane({required this.shop});

  final Shop shop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(itemsProvider(shop.id));
    return items.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) =>
          const Center(child: Text('Couldn’t load the catalogue.')),
      data: (all) {
        final rows = <Widget>[];
        String? category;
        for (final item in all) {
          if (item.category != category) {
            category = item.category;
            rows.add(_Heading(category));
          }
          rows.add(
            ListTile(
              dense: true,
              title: Text(item.name),
              subtitle: Text(
                item.inStock ? '${item.stock} in stock' : 'Out of stock',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(formatPaise(item.pricePaise)),
                  IconButton(
                    tooltip: 'Change ${item.name}',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _EditItemDialog(shop: shop, item: item),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: rows,
        );
      },
    );
  }
}

class _EditItemDialog extends ConsumerStatefulWidget {
  const _EditItemDialog({required this.shop, required this.item});

  final Shop shop;
  final Item item;

  @override
  ConsumerState<_EditItemDialog> createState() => _EditItemDialogState();
}

class _EditItemDialogState extends ConsumerState<_EditItemDialog> {
  late final _price = TextEditingController(
    text: (widget.item.pricePaise / 100).toStringAsFixed(
      widget.item.pricePaise % 100 == 0 ? 0 : 2,
    ),
  );
  late final _stock = TextEditingController(text: '${widget.item.stock}');
  String? _problem;
  bool _saving = false;

  @override
  void dispose() {
    _price.dispose();
    _stock.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // The same limits as the security rules: whole paise from ₹0.01 to
    // ₹1,00,000, and stock from 0 to 1,00,000
    final paise = parseRupees(_price.text);
    final stock = int.tryParse(_stock.text.trim());
    if (paise == null || paise <= 0 || paise > 10000000) {
      return setState(
        () => _problem = 'Enter a price in rupees, like 40 or 40.50.',
      );
    }
    if (stock == null || stock < 0 || stock > 100000) {
      return setState(
        () => _problem = 'Enter how many are in stock, 0 or more.',
      );
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await ref
          .read(shopRepositoryProvider)
          .saveItem(
            widget.shop.id,
            widget.item.copyWith(pricePaise: paise, stock: stock),
          );
      if (mounted) Navigator.of(context).pop();
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _problem = 'Couldn’t save it. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item.name),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _price,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Price',
                prefixText: '₹ ',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _stock,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'In stock',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _save(),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 12),
              Text(
                _problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

extension<T> on Iterable<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    T? found;
    for (final e in this) {
      if (test(e)) found = e;
    }
    return found;
  }
}
