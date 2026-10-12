import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../accounts/accounts_providers.dart';
import 'album.dart';
import 'sources_service.dart';
import 'timeline_query.dart';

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

/// The total match count [query] would find, per included Account — shown
/// before a Review Session starts so an unmanageable filter can be
/// tightened. Recomputes whenever [query] changes, since [TimelineQuery]'s
/// equality already covers every filter field and the Account selection.
@riverpod
Future<Map<String, int>> timelineQueryPreview(Ref ref, TimelineQuery query) =>
    ref.watch(sourcesServiceProvider).previewTimelineQuery(query);
