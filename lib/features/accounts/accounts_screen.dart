import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cache/cache_providers.dart';
import '../../core/immich/server_version.dart';
import '../review/video_providers.dart';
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
  final _cacheController = TextEditingController();

  /// One controller reused by the rename dialog. Disposing a per-dialog
  /// controller would race the dialog's own dismissal animation.
  final _renameController = TextEditingController();

  ServerVersion? _connectedVersion;
  String? _serverError;
  String? _keyError;
  String? _cacheError;
  bool _busy = false;

  /// Whether a freshly-landed video starts muted (#6) — the default this
  /// screen's own switch lets the Reviewer override.
  bool _videoMutedByDefault = defaultVideoMuted;

  @override
  void initState() {
    super.initState();
    ref.read(serverUrlProvider.future).then((url) {
      if (url != null && mounted) _serverController.text = url;
    });
    ref.read(cacheBudgetBytesProvider.future).then((bytes) {
      if (mounted) {
        _cacheController.text = _formatGb(bytes ?? defaultCacheBudgetBytes);
      }
    });
    ref.read(videoMutedSettingProvider.future).then((muted) {
      if (mounted) {
        setState(() => _videoMutedByDefault = muted ?? defaultVideoMuted);
      }
    });
  }

  @override
  void dispose() {
    _serverController.dispose();
    _keyController.dispose();
    _cacheController.dispose();
    _renameController.dispose();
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
    } catch (error) {
      // Never leave the button simply re-enabling with nothing said.
      if (mounted) setState(() => _serverError = _unexpected(error));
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
    } catch (error) {
      if (mounted) setState(() => _keyError = _unexpected(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _unexpected(Object error) =>
      'Something went wrong and the app could not explain it: $error';

  String _formatGb(int bytes) =>
      (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

  Future<void> _saveCacheBudget() async {
    final gb = double.tryParse(_cacheController.text.trim());
    if (gb == null || gb <= 0) {
      setState(
        () => _cacheError = 'Enter a cache size in GB greater than zero.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _cacheError = null;
    });
    try {
      final bytes = (gb * 1024 * 1024 * 1024).round();
      await ref.read(appDatabaseProvider).setCacheBudgetBytes(bytes);
      ref.invalidate(cacheBudgetBytesProvider);
      // The running cache keeps its old budget until it's next built; no
      // active Review Session exists on this screen to disrupt by rebuilding
      // it now.
      ref.invalidate(diskImageCacheProvider);
    } catch (error) {
      if (mounted) setState(() => _cacheError = _unexpected(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// No validation needed, unlike [_saveCacheBudget] — a switch can't be
  /// malformed, so this saves immediately rather than waiting on a button.
  Future<void> _setVideoMutedByDefault(bool muted) async {
    setState(() => _videoMutedByDefault = muted);
    await ref.read(appDatabaseProvider).setDefaultMuted(muted);
    ref.invalidate(videoMutedSettingProvider);
  }

  Future<void> _rename(Account account) async {
    _renameController.text = account.label ?? '';
    final controller = _renameController;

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
    if (label == null) return;
    try {
      await _service.rename(account, label);
    } catch (error) {
      if (mounted) setState(() => _keyError = _unexpected(error));
    }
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
    if (!(confirmed ?? false)) return;
    try {
      await _service.remove(account);
    } on AccountFailure catch (failure) {
      if (mounted) setState(() => _keyError = failure.message);
    } catch (error) {
      if (mounted) setState(() => _keyError = _unexpected(error));
    }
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
              const SizedBox(height: 32),
              _section('Cache'),
              TextField(
                controller: _cacheController,
                decoration: const InputDecoration(
                  labelText: 'Cache size (GB)',
                  helperText:
                      'Oldest cached thumbnails and previews are evicted first',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onSubmitted: (_) => _busy ? null : _saveCacheBudget(),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _saveCacheBudget,
                child: const Text('Save'),
              ),
              if (_cacheError case final error?)
                _error(error, key: const Key('cache-error')),
              const SizedBox(height: 32),
              _section('Playback'),
              SwitchListTile(
                key: const Key('default-muted-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Videos start muted'),
                subtitle: const Text(
                  'Turn off to have videos play with sound by default',
                ),
                value: _videoMutedByDefault,
                onChanged: _setVideoMutedByDefault,
              ),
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
