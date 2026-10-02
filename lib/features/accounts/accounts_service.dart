import '../../core/db/app_database.dart';
import '../../core/immich/immich_client.dart';
import '../../core/immich/immich_failure.dart';
import '../../core/immich/immich_user.dart';
import '../../core/immich/server_version.dart';
import '../../core/immich/transport.dart';
import 'account.dart';
import 'account_failure.dart';
import 'api_key_store.dart';

/// Builds a client for a server URL. Lets tests supply a fake transport.
typedef ClientFactory = ImmichClient Function(Uri baseUrl);

/// Configuring the server and the Accounts this app can act as.
class AccountsService {
  AccountsService({
    required AppDatabase database,
    required ApiKeyStore keyStore,
    required this.clientFactory,
  }) : _db = database,
       _keys = keyStore;

  final AppDatabase _db;
  final ApiKeyStore _keys;

  /// How a client is built for a server URL.
  final ClientFactory clientFactory;

  Future<String?> serverUrl() => _db.serverUrl();

  Stream<List<Account>> watchAccounts() =>
      _db.watchAccounts().map((rows) => rows.map(_toDomain).toList());

  Future<List<Account>> accounts() async =>
      (await _db.allAccounts()).map(_toDomain).toList();

  /// Points the app at a server, refusing one too old to work against.
  ///
  /// Returns the version found, so the Reviewer can see what they connected to.
  Future<ServerVersion> setServerUrl(String url) async {
    final client = clientFactory(_normalise(url));
    final version = await _run(() => client.assertSupportedServer());
    await _db.setServerUrl(_normalise(url).toString());
    return version;
  }

  /// Validates [apiKey] against the configured server and stores the Account.
  ///
  /// The key is only written to the keychain once Immich has confirmed it, so a
  /// mistyped key is never persisted.
  Future<Account> addAccount(String apiKey) async {
    final client = await _client();
    final ImmichUser user = await _run(
      () => client.currentUser(apiKey: apiKey.trim()),
      onRejected: () => const InvalidApiKey(),
    );

    final row = AccountRow(
      id: user.id,
      name: user.name,
      email: user.email,
      addedAt: DateTime.now(),
    );
    await _db.upsertAccount(row);
    await _keys.write(user.id, apiKey.trim());
    return _toDomain(row);
  }

  /// Re-checks a stored Account's key.
  ///
  /// A rejection here means the key has been revoked, not mistyped: it worked
  /// when the Account was added.
  Future<ImmichUser> revalidate(Account account) async {
    final client = await _client();
    final apiKey = await _keys.read(account.id);
    if (apiKey == null) throw RevokedApiKey(account.displayName);

    return _run(
      () => client.currentUser(apiKey: apiKey),
      onRejected: () => RevokedApiKey(account.displayName),
    );
  }

  Future<void> rename(Account account, String? label) async {
    final trimmed = label?.trim();
    await _db.renameAccount(
      account.id,
      trimmed == null || trimmed.isEmpty ? null : trimmed,
    );
  }

  /// Forgets an Account, taking its key out of the keychain with it.
  Future<void> remove(Account account) async {
    await _db.deleteAccount(account.id);
    await _keys.delete(account.id);
  }

  /// The API key for [accountId], or null if it is not in the keychain.
  Future<String?> apiKeyFor(String accountId) => _keys.read(accountId);

  static Account _toDomain(AccountRow row) => Account(
    id: row.id,
    name: row.name,
    email: row.email,
    label: row.label,
    addedAt: row.addedAt,
  );

  Future<ImmichClient> _client() async {
    final url = await _db.serverUrl();
    if (url == null) throw const NoServerConfigured();
    return clientFactory(Uri.parse(url));
  }

  /// Translates client failures into Account failures, which say what the
  /// Reviewer should do about them.
  Future<T> _run<T>(
    Future<T> Function() call, {
    AccountFailure Function()? onRejected,
  }) async {
    try {
      return await call();
    } on ApiKeyRejected {
      throw onRejected?.call() ?? const InvalidApiKey();
    } on ImmichFailure catch (failure) {
      throw ServerProblem(failure);
    } on TransportUnreachable catch (e) {
      throw ServerProblem(ServerUnreachable(e.cause));
    }
  }

  /// Accepts what a person would type and makes it an API root.
  static Uri _normalise(String url) {
    var text = url.trim();
    if (!text.startsWith('http://') && !text.startsWith('https://')) {
      text = 'https://$text';
    }
    text = text.replaceAll(RegExp(r'/+$'), '');
    if (!text.endsWith('/api')) text = '$text/api';
    return Uri.parse(text);
  }
}
