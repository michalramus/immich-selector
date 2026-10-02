import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../accounts/accounts_providers.dart';
import 'album.dart';
import 'sources_service.dart';

part 'sources_providers.g.dart';

@Riverpod(keepAlive: true)
SourcesService sourcesService(Ref ref) => SourcesService(
  accountsService: ref.watch(accountsServiceProvider),
  clientFactory: ref.watch(immichClientFactoryProvider),
);

/// Every Album the configured Accounts can see.
@riverpod
Future<List<Album>> albumList(Ref ref) =>
    ref.watch(sourcesServiceProvider).listAlbums();
