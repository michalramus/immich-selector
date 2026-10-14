import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../accounts/accounts_providers.dart';
import 'sessions_service.dart';

part 'sessions_providers.g.dart';

@Riverpod(keepAlive: true)
SessionsService sessionsService(Ref ref) =>
    SessionsService(database: ref.watch(appDatabaseProvider));

/// The Sessions list's own provider - plain, not keepAlive, so the screen can
/// `ref.invalidate` it after a resume/abandon to pick up what just changed
/// without needing a live `Stream` over two joined tables.
@riverpod
Future<List<SessionSummary>> openSessions(Ref ref) =>
    ref.watch(sessionsServiceProvider).openSessions();
