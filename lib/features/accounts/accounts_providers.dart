import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/db/app_database.dart';
import 'account.dart';
import '../../core/immich/http_client_transport.dart';
import '../../core/immich/immich_client.dart';
import '../../core/immich/transport.dart';
import 'accounts_service.dart';
import 'api_key_store.dart';

part 'accounts_providers.g.dart';

@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
}

@Riverpod(keepAlive: true)
ApiKeyStore apiKeyStore(Ref ref) => ApiKeyStore();

/// Builds clients, reusing one transport — and so one connection pool — per
/// server URL, instead of leaking an HTTP client on every call.
@Riverpod(keepAlive: true)
ClientFactory immichClientFactory(Ref ref) {
  final transports = <String, HttpClientTransport>{};
  ref.onDispose(() {
    for (final transport in transports.values) {
      transport.close();
    }
  });

  return (baseUrl) {
    final HttpTransport transport = transports.putIfAbsent(
      baseUrl.toString(),
      () => HttpClientTransport(baseUrl: baseUrl),
    );
    return ImmichClient(baseUrl: baseUrl, transport: transport);
  };
}

@Riverpod(keepAlive: true)
AccountsService accountsService(Ref ref) => AccountsService(
  database: ref.watch(appDatabaseProvider),
  keyStore: ref.watch(apiKeyStoreProvider),
  clientFactory: ref.watch(immichClientFactoryProvider),
);

/// The configured server URL, or null before one is set.
@riverpod
Future<String?> serverUrl(Ref ref) =>
    ref.watch(accountsServiceProvider).serverUrl();

/// The configured Accounts, in the order they were added.
@riverpod
Stream<List<Account>> accountList(Ref ref) =>
    ref.watch(accountsServiceProvider).watchAccounts();
