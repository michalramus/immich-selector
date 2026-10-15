import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/immich/immich_client.dart';
import '../accounts/accounts_providers.dart';

/// Resolves the client and API key to reach [assetId] with — whichever
/// configured Account can see it. Shared by every per-Asset media lookup:
/// `image_providers.dart`'s thumbnail/preview/original fetches and
/// `video_providers.dart`'s playback URL all start here.
Future<(ImmichClient client, String apiKey)> resolveViewingClient(
  Ref ref,
  String viewingAccountId,
  String assetId,
) async {
  final accounts = ref.watch(accountsServiceProvider);
  final serverUrl = await accounts.serverUrl();
  final apiKey = await accounts.apiKeyFor(viewingAccountId);
  if (serverUrl == null || apiKey == null) {
    throw StateError(
      'No usable Account to fetch Asset $assetId\'s media with.',
    );
  }

  final client = ref.watch(immichClientFactoryProvider)(Uri.parse(serverUrl));
  return (client, apiKey);
}
