import 'album.dart';
import 'timeline_query.dart';

/// Where a Review Set comes from: an Album or a Timeline Query (CONTEXT.md).
///
/// This is the key a Review Session is keyed by — [AlbumSource] and
/// [TimelineQuerySource] forward `==`/`hashCode` to the value they wrap, so
/// two Sources built from equal Albums/Timeline Queries are themselves equal,
/// letting a provider keyed on [Source] cache correctly.
sealed class Source {
  const Source();

  /// Dispatches on the `type` discriminator [toJson] wrote.
  factory Source.fromJson(Map<String, Object?> json) => switch (json['type']) {
    'album' => AlbumSource(
      Album.fromJson(json['album']! as Map<String, Object?>),
    ),
    'query' => TimelineQuerySource(
      TimelineQuery.fromJson(json['query']! as Map<String, Object?>),
    ),
    final type => throw FormatException('Unknown Source type: $type'),
  };

  /// A human-readable label for the Review Set's screen title.
  String get title;

  /// A stable identity for the "already executed" guard (ADR-0008) - a
  /// plain string rather than Dart's `==`/`hashCode`, because it has to be
  /// stored in SQLite and compared across app runs, not just within one.
  String get executionKey;

  /// This Source's own definition, for a persisted Review Session (#9) -
  /// "the stored Source is its definition, not its results", so resuming
  /// reconstructs it via [fromJson] without re-browsing Albums or Timeline
  /// Queries.
  Map<String, Object?> toJson();
}

/// A Review Set drawn from one Album.
final class AlbumSource extends Source {
  const AlbumSource(this.album);

  final Album album;

  @override
  String get title => album.name;

  @override
  String get executionKey => 'album:${album.id}';

  @override
  Map<String, Object?> toJson() => {'type': 'album', 'album': album.toJson()};

  @override
  bool operator ==(Object other) =>
      other is AlbumSource && other.album == album;

  @override
  int get hashCode => album.hashCode;
}

/// A Review Set drawn from one Timeline Query.
final class TimelineQuerySource extends Source {
  const TimelineQuerySource(this.query);

  final TimelineQuery query;

  @override
  String get title => query.title;

  @override
  String get executionKey => 'query:${query.executionKey}';

  @override
  Map<String, Object?> toJson() => {'type': 'query', 'query': query.toJson()};

  @override
  bool operator ==(Object other) =>
      other is TimelineQuerySource && other.query == query;

  @override
  int get hashCode => query.hashCode;
}
