import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../cart/cart_controller.dart';
import '../orders/orders_screen.dart';
import '../owner/owner_dashboard.dart';
import 'account.dart';
import 'auth.dart';

/// Sign in, or, once signed in, the profile, sign out and delete account.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Your account')),
      body: user.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) =>
            const Center(child: Text('Couldn’t check who’s signed in.')),
        data: (user) =>
            user == null ? const SignInView() : _SignedIn(user: user),
      ),
    );
  }
}

/// The ways to sign in: Google, or a phone number and a texted code.
class SignInView extends ConsumerStatefulWidget {
  const SignInView({super.key});

  @override
  ConsumerState<SignInView> createState() => _SignInViewState();
}

class _SignInViewState extends ConsumerState<SignInView> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  String? _verificationId;
  String? _sentTo;
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() step) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await step();
    } on SignInException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Sign-in swaps this view for the profile, which disposes it: so the
  // account service, not this view's ref, carries on after the sign-in.
  Future<void> _google() =>
      _run(() => ref.read(accountServiceProvider).signInWithGoogle());

  Future<void> _sendCode() => _run(() async {
    final phone = indianMobile(_phone.text);
    if (phone == null) {
      throw const SignInException('Enter a 10-digit Indian mobile number.');
    }
    final id = await ref.read(accountServiceProvider).sendCode(phone);
    if (id == null || !mounted) return; // the phone confirmed it by itself
    setState(() {
      _verificationId = id;
      _sentTo = phone;
    });
  });

  Future<void> _confirm() => _run(() async {
    if (_code.text.trim().length != 6) {
      throw const SignInException('The code is 6 digits.');
    }
    await ref
        .read(accountServiceProvider)
        .confirmCode(_verificationId!, _code.text);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final demo = ref.watch(authRepositoryProvider) is DemoAuthRepository;
    final waitingForCode = _verificationId != null;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Sign in', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          'Your cart is kept on every phone you sign in on, and you can '
          'follow your orders.',
          style: theme.textTheme.bodyMedium,
        ),
        if (demo) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Demo sign-in: this build has no Firebase yet. Google signs in '
                'a demo shopper, and any mobile number takes the code '
                '${DemoAuthRepository.demoCode}.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _busy ? null : _google,
          icon: const Icon(Icons.account_circle_outlined),
          label: const Text('Continue with Google'),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'or with your phone',
                style: theme.textTheme.bodySmall,
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: 16),
        if (!waitingForCode) ...[
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            decoration: const InputDecoration(
              labelText: 'Mobile number',
              prefixText: '+91 ',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _sendCode(),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _busy ? null : _sendCode,
            child: const Text('Text me a code'),
          ),
        ] else ...[
          Text('We texted a 6-digit code to $_sentTo.'),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            autofillHints: const [AutofillHints.oneTimeCode],
            decoration: const InputDecoration(
              labelText: 'Code',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _confirm(),
          ),
          const SizedBox(height: 4),
          FilledButton(
            onPressed: _busy ? null : _confirm,
            child: const Text('Sign in'),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _verificationId = null;
                    _code.clear();
                  }),
            child: const Text('Use a different number'),
          ),
        ],
        if (_problem != null) ...[
          const SizedBox(height: 16),
          Text(
            _problem!,
            style: TextStyle(color: theme.colorScheme.error),
            semanticsLabel: 'Problem: $_problem',
          ),
        ],
      ],
    );
  }
}

class _SignedIn extends ConsumerStatefulWidget {
  const _SignedIn({required this.user});

  final AppUser user;

  @override
  ConsumerState<_SignedIn> createState() => _SignedInState();
}

class _SignedInState extends ConsumerState<_SignedIn> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();

  /// The profile last shown in the form, and whether they've typed since:
  /// until they do, the form follows the saved profile.
  Profile? _shown;
  bool _edited = false;
  String? _note;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final phone = _phone.text.trim();
    if (phone.isNotEmpty && indianMobile(phone) == null) {
      setState(
        () =>
            _note = 'Enter a 10-digit Indian mobile number, or leave it empty.',
      );
      return;
    }
    await ref
        .read(profileRepositoryProvider)
        .save(
          widget.user.uid,
          Profile(
            name: _name.text.trim(),
            phone: phone.isEmpty ? '' : indianMobile(phone)!,
            address: _address.text.trim(),
          ),
        );
    if (mounted) {
      setState(() {
        _note = 'Saved.';
        _edited = false;
      });
    }
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete your account?'),
        content: const Text(
          'This deletes your profile, your cart and your sign-in. It can’t be '
          'undone. Orders you placed stay with the shop for its records.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep my account'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete everything'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await ref
          .read(accountServiceProvider)
          .deleteAccount(ref.read(cartRepositoryProvider));
    } on SignInException catch (e) {
      if (mounted) setState(() => _note = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = ref.watch(profileProvider).value;
    if (profile != null && !_edited && !identical(profile, _shown)) {
      _shown = profile;
      _name.text = profile.name;
      _phone.text = profile.phone;
      _address.text = profile.address;
    }
    final owned = ref.watch(ownedShopsProvider);
    final who = widget.user.name.isNotEmpty
        ? widget.user.name
        : (widget.user.phone.isNotEmpty ? widget.user.phone : 'you');
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Signed in as $who', style: theme.textTheme.titleMedium),
        if (owned.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final shop in owned)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storefront_outlined),
              title: Text('Run ${shop.name}'),
              subtitle: const Text('Orders and catalogue'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => OwnerDashboard(shop: shop),
                ),
              ),
            ),
        ],
        const SizedBox(height: 24),
        TextField(
          controller: _name,
          onChanged: (_) => _edited = true,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.name],
          decoration: const InputDecoration(
            labelText: 'Name',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _phone,
          onChanged: (_) => _edited = true,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          decoration: const InputDecoration(
            labelText: 'Mobile number',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _address,
          onChanged: (_) => _edited = true,
          minLines: 2,
          maxLines: 4,
          autofillHints: const [AutofillHints.fullStreetAddress],
          decoration: const InputDecoration(
            labelText: 'Address for deliveries',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _save, child: const Text('Save')),
        if (_note != null) ...[
          const SizedBox(height: 8),
          Text(_note!, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 24),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.receipt_long_outlined),
          title: const Text('Your orders'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const OrdersScreen())),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () => ref.read(accountServiceProvider).signOut(),
          child: const Text('Sign out'),
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: _delete,
          child: const Text('Delete my account'),
        ),
      ],
    );
  }
}
