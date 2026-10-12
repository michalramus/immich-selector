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

  /// A human-readable label for the Review Set's screen title.
  String get title;
}

/// A Review Set drawn from one Album.
final class AlbumSource extends Source {
  const AlbumSource(this.album);

  final Album album;

  @override
  String get title => album.name;

  @override
  bool operator ==(Object other) => other is AlbumSource && other.album == album;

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
  bool operator ==(Object other) =>
      other is TimelineQuerySource && other.query == query;

  @override
  int get hashCode => query.hashCode;
}
