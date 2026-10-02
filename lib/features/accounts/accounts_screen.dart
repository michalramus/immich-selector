import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/immich/server_version.dart';
import 'account.dart';
import 'account_failure.dart';
import 'accounts_providers.dart';
import 'accounts_service.dart';

/// Where the Reviewer points the app at Immich and says who it may act as.
class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({super.key});

  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  final _serverController = TextEditingController();
  final _keyController = TextEditingController();

  ServerVersion? _connectedVersion;
  String? _serverError;
  String? _keyError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ref.read(serverUrlProvider.future).then((url) {
      if (url != null && mounted) _serverController.text = url;
    });
  }

  @override
  void dispose() {
    _serverController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  AccountsService get _service => ref.read(accountsServiceProvider);

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _serverError = null;
      _connectedVersion = null;
    });
    try {
      final version = await _service.setServerUrl(_serverController.text);
      ref.invalidate(serverUrlProvider);
      if (mounted) setState(() => _connectedVersion = version);
    } on AccountFailure catch (failure) {
      if (mounted) setState(() => _serverError = failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addAccount() async {
    setState(() {
      _busy = true;
      _keyError = null;
    });
    try {
      await _service.addAccount(_keyController.text);
      if (mounted) _keyController.clear();
    } on AccountFailure catch (failure) {
      if (mounted) setState(() => _keyError = failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(Account account) async {
    final controller = TextEditingController(text: account.label ?? '');
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Rename ${account.name}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Name',
            helperText: 'Leave empty to use the name Immich reports',
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (label != null) await _service.rename(account, label);
  }

  Future<void> _remove(Account account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${account.displayName}?'),
        content: const Text(
          'Its API key is deleted from the keychain. Nothing in Immich changes, '
          'and Assets this Account owns can no longer be deleted by this app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await _service.remove(account);
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountListProvider);
    final serverUrl = ref.watch(serverUrlProvider).value;

    return Scaffold(
      appBar: AppBar(title: const Text('Immich Selector')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              _section('Server'),
              TextField(
                controller: _serverController,
                decoration: const InputDecoration(
                  labelText: 'Immich server URL',
                  hintText: 'immich.example.com',
                ),
                onSubmitted: (_) => _busy ? null : _connect(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton(
                    onPressed: _busy ? null : _connect,
                    child: Text(serverUrl == null ? 'Connect' : 'Change'),
                  ),
                  const SizedBox(width: 16),
                  if (_connectedVersion case final version?)
                    Expanded(
                      child: Text(
                        'Connected to Immich $version',
                        key: const Key('server-connected'),
                      ),
                    ),
                ],
              ),
              if (_serverError case final error?)
                _error(error, key: const Key('server-error')),
              const SizedBox(height: 32),
              _section(
                accounts.value == null || accounts.value!.length < 2
                    ? 'Account'
                    : 'Accounts',
              ),
              ...switch (accounts) {
                AsyncError(:final error) => [Text('$error')],
                AsyncData(:final value) => value.map(_accountTile),
                _ => const [
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Loading Accounts…'),
                  ),
                ],
              },
              const SizedBox(height: 16),
              TextField(
                controller: _keyController,
                decoration: InputDecoration(
                  labelText: (accounts.value ?? []).isEmpty
                      ? 'Immich API key'
                      : 'API key of another Account',
                  helperText: 'Stored in your keychain, never on disk',
                ),
                obscureText: true,
                onSubmitted: (_) => _busy ? null : _addAccount(),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy || serverUrl == null ? null : _addAccount,
                child: const Text('Add Account'),
              ),
              if (_keyError case final error?)
                _error(error, key: const Key('key-error')),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _error(String message, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );

  Widget _accountTile(Account account) => Card(
    child: ListTile(
      title: Text(account.displayName),
      subtitle: Text(account.email),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Rename',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _rename(account),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _remove(account),
          ),
        ],
      ),
    ),
  );
}
