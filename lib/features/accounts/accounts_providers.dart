import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/db/app_database.dart';
import 'account.dart';
import '../../core/immich/http_client_transport.dart';
import '../../core/immich/immich_client.dart';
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

@Riverpod(keepAlive: true)
AccountsService accountsService(Ref ref) => AccountsService(
  database: ref.watch(appDatabaseProvider),
  keyStore: ref.watch(apiKeyStoreProvider),
  clientFactory: (baseUrl) => ImmichClient(
    baseUrl: baseUrl,
    transport: HttpClientTransport(baseUrl: baseUrl),
  ),
);

/// The configured server URL, or null before one is set.
@riverpod
Future<String?> serverUrl(Ref ref) =>
    ref.watch(accountsServiceProvider).serverUrl();

/// The configured Accounts, in the order they were added.
@riverpod
Stream<List<Account>> accountList(Ref ref) =>
    ref.watch(accountsServiceProvider).watchAccounts();
