import '../../core/immich/album.dart';
import '../accounts/account_failure.dart';
import '../accounts/accounts_service.dart';
import 'album.dart';
import 'timeline_query.dart';

/// Browsing the Albums the configured Accounts can see.
///
/// Builds on [AccountsService] for the server URL and each Account's key,
/// rather than re-deriving either.
class SourcesService {
  SourcesService({
    required AccountsService accountsService,
    required this.clientFactory,
  }) : _accounts = accountsService;

  final AccountsService _accounts;

  /// How a client is built for the configured server URL.
  final ClientFactory clientFactory;

  /// Every Album visible to any configured Account, each with its contributing
  /// Owners and whether every one of them has a configured Account.
  ///
  /// One `/albums` call per configured Account, in the order they were added;
  /// an Album seen by more than one Account is kept once, attributed to
  /// whichever Account saw it first — that Account's key is used for
  /// everything else this Album needs for the rest of a Review Session, since
  /// any member of a shared Album can see every Asset in it regardless of who
  /// owns which.
  Future<List<Album>> listAlbums() async {
    final accounts = await _accounts.accounts();
    if (accounts.isEmpty) return [];

    final serverUrl = await _accounts.serverUrl();
    if (serverUrl == null) throw const NoServerConfigured();
    final client = clientFactory(Uri.parse(serverUrl));

    final apiKeys = <String, String>{};
    for (final account in accounts) {
      final apiKey = await _accounts.apiKeyFor(account.id);
      if (apiKey != null) apiKeys[account.id] = apiKey;
    }
    final accountById = {for (final account in accounts) account.id: account};

    final summaries = <ImmichAlbumSummary>[];
    final viewingAccountIdByAlbumId = <String, String>{};
    for (final account in accounts) {
      final apiKey = apiKeys[account.id];
      if (apiKey == null) continue;
      final seen = await client.albums(apiKey: apiKey);
      for (final summary in seen) {
        if (viewingAccountIdByAlbumId.containsKey(summary.id)) continue;
        viewingAccountIdByAlbumId[summary.id] = account.id;
        summaries.add(summary);
      }
    }

    final albums = <Album>[];
    for (final summary in summaries) {
      final viewingAccountId = viewingAccountIdByAlbumId[summary.id]!;
      final viewingApiKey = apiKeys[viewingAccountId]!;

      List<ImmichContributorCount>? contributorCounts;
      if (summary.shared) {
        final detail = await client.albumDetail(
          apiKey: viewingApiKey,
          albumId: summary.id,
        );
        contributorCounts = detail.contributorCounts;
      }

      String displayName(String ownerId) {
        if (accountById[ownerId] case final account?) {
          return account.displayName;
        }
        for (final member in summary.members) {
          if (member.id == ownerId) return member.name;
        }
        // Only an Album's member can contribute an Asset to it, and every
        // member is in `summary.members` — this should be unreachable.
        return ownerId;
      }

      bool hasAccount(String ownerId) => accountById.containsKey(ownerId);

      final owners = contributorCounts == null || contributorCounts.isEmpty
          ? [
              Owner(
                id: summary.ownerId,
                displayName: displayName(summary.ownerId),
                assetCount: summary.assetCount,
                hasAccount: hasAccount(summary.ownerId),
              ),
            ]
          : _ownerFirst(
              contributorCounts
                  .map(
                    (count) => Owner(
                      id: count.userId,
                      displayName: displayName(count.userId),
                      assetCount: count.assetCount,
                      hasAccount: hasAccount(count.userId),
                    ),
                  )
                  .toList(),
              summary.ownerId,
            );

      albums.add(
        Album(
          id: summary.id,
          name: summary.name,
          assetCount: summary.assetCount,
          createdAt: summary.createdAt,
          updatedAt: summary.updatedAt,
          startDate: summary.startDate,
          endDate: summary.endDate,
          thumbnailAssetId: summary.thumbnailAssetId,
          viewingAccountId: viewingAccountId,
          owners: owners,
        ),
      );
    }

    return albums;
  }

  /// The total match count [query] would find, per included Account.
  ///
  /// Immich's search has no Owner filter and returns only the key holder's
  /// own Assets, so this issues one `/search/statistics` call per included
  /// Account - the current, non-deprecated way to get a count without
  /// fetching any Assets - the same Accounts a Review Session itself will
  /// search when it actually runs the query. Shown before a Session starts
  /// so an unmanageable filter can be tightened.
  ///
  /// One Account's search failing (a revoked key, a transient server error)
  /// never hides the others' counts — this is a preview, not the Session
  /// itself, so a partial answer beats no answer.
  Future<Map<String, int>> previewTimelineQuery(TimelineQuery query) async {
    if (query.accountIds.isEmpty) return {};

    final serverUrl = await _accounts.serverUrl();
    if (serverUrl == null) throw const NoServerConfigured();
    final client = clientFactory(Uri.parse(serverUrl));

    final totals = <String, int>{};
    for (final accountId in query.accountIds) {
      final apiKey = await _accounts.apiKeyFor(accountId);
      if (apiKey == null) continue;
      try {
        totals[accountId] = await client.searchStatistics(
          apiKey: apiKey,
          filter: query.toFilter(),
        );
      } on Exception {
        continue;
      }
    }
    return totals;
  }
}

/// `contributorCounts` carries no ordering guarantee, but [Album.owners]
/// documents "owner first" — the owner-grouping in `album_sort.dart` relies
/// on it. Moves [ownerId]'s entry to the front, leaving the rest in place.
List<Owner> _ownerFirst(List<Owner> owners, String ownerId) {
  final index = owners.indexWhere((owner) => owner.id == ownerId);
  if (index <= 0) return owners;
  final owner = owners.removeAt(index);
  owners.insert(0, owner);
  return owners;
}
