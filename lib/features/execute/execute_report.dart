import 'dart:convert';
import 'dart:io';

/// What happened to one Asset in an Execute or Remove from Album run.
///
/// [pending] is the "before" state every real-run entry is written with,
/// overwritten with its final outcome once the run actually attempts it -
/// the acceptance criterion that a report is written "before and after the
/// deletions" (so a crash mid-run still leaves a readable "before").
enum ExecuteOutcome {
  pending,
  wouldDelete,
  deleted,
  failed,
  locked,
  removedFromAlbum,
}

/// One Asset's line in an [ExecuteReport].
class ExecuteReportEntry {
  const ExecuteReportEntry({
    required this.assetId,
    required this.ownerId,
    required this.ownerName,
    required this.filename,
    required this.capturedAt,
    required this.outcome,
    this.failureReason,
  });

  factory ExecuteReportEntry.fromJson(Map<String, Object?> json) =>
      ExecuteReportEntry(
        assetId: json['assetId']! as String,
        ownerId: json['ownerId']! as String,
        ownerName: json['ownerName']! as String,
        filename: json['filename']! as String,
        capturedAt: DateTime.parse(json['capturedAt']! as String),
        outcome: ExecuteOutcome.values.byName(json['outcome']! as String),
        failureReason: json['failureReason'] as String?,
      );

  final String assetId;
  final String ownerId;
  final String ownerName;
  final String filename;
  final DateTime capturedAt;
  final ExecuteOutcome outcome;

  /// Why [outcome] is [ExecuteOutcome.failed]; null otherwise.
  final String? failureReason;

  /// A copy with a new [outcome] - the "after" rewrite, turning [pending]
  /// into whatever actually happened.
  ExecuteReportEntry withOutcome(
    ExecuteOutcome outcome, {
    String? failureReason,
  }) => ExecuteReportEntry(
    assetId: assetId,
    ownerId: ownerId,
    ownerName: ownerName,
    filename: filename,
    capturedAt: capturedAt,
    outcome: outcome,
    failureReason: failureReason,
  );

  Map<String, Object?> toJson() => {
    'assetId': assetId,
    'ownerId': ownerId,
    'ownerName': ownerName,
    'filename': filename,
    'capturedAt': capturedAt.toIso8601String(),
    'outcome': outcome.name,
    'failureReason': ?failureReason,
  };

  @override
  bool operator ==(Object other) =>
      other is ExecuteReportEntry &&
      other.assetId == assetId &&
      other.ownerId == ownerId &&
      other.ownerName == ownerName &&
      other.filename == filename &&
      other.capturedAt == capturedAt &&
      other.outcome == outcome &&
      other.failureReason == failureReason;

  @override
  int get hashCode => Object.hash(
    assetId,
    ownerId,
    ownerName,
    filename,
    capturedAt,
    outcome,
    failureReason,
  );
}

/// What one Execute (dry run or real) or Remove from Album run did, or would
/// do - every Asset ids, Owners, filenames, timestamps and outcomes it
/// handled, recoverable by id even from a mistaken run.
class ExecuteReport {
  const ExecuteReport({
    required this.generatedAt,
    required this.sourceTitle,
    required this.sourceKey,
    required this.dryRun,
    required this.entries,
  });

  factory ExecuteReport.fromJson(Map<String, Object?> json) => ExecuteReport(
    generatedAt: DateTime.parse(json['generatedAt']! as String),
    sourceTitle: json['sourceTitle']! as String,
    sourceKey: json['sourceKey']! as String,
    dryRun: json['dryRun']! as bool,
    entries: (json['entries']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(ExecuteReportEntry.fromJson)
        .toList(),
  );

  final DateTime generatedAt;
  final String sourceTitle;
  final String sourceKey;
  final bool dryRun;
  final List<ExecuteReportEntry> entries;

  /// A copy with [entries] replaced - the "after" rewrite of the same run.
  ExecuteReport withEntries(List<ExecuteReportEntry> entries) => ExecuteReport(
    generatedAt: generatedAt,
    sourceTitle: sourceTitle,
    sourceKey: sourceKey,
    dryRun: dryRun,
    entries: entries,
  );

  Map<String, Object?> toJson() => {
    'generatedAt': generatedAt.toIso8601String(),
    'sourceTitle': sourceTitle,
    'sourceKey': sourceKey,
    'dryRun': dryRun,
    'entries': entries.map((e) => e.toJson()).toList(),
  };
}

/// Writes an [ExecuteReport] to disk, "reachable from the app" per the
/// issue - the Execute screen shows [write]'s returned [File]'s path plus a
/// reveal-in-file-manager button.
///
/// Takes [directory] directly rather than reaching for `path_provider`
/// itself, the same seam `DiskImageCache` uses: production wiring resolves
/// the real directory and hands it in, tests pass a temp one.
class ExecuteReportWriter {
  ExecuteReportWriter(this.directory) {
    directory.createSync(recursive: true);
  }

  final Directory directory;

  /// Writes [report] under [fileName], overwriting whatever was there - a
  /// caller reuses the same [fileName] for a run's "before" and "after"
  /// write (see [fileNameFor]) so the final file is the only file, not two.
  Future<File> write(ExecuteReport report, String fileName) async {
    final file = File('${directory.path}/$fileName');
    await file.writeAsString(jsonEncode(report.toJson()));
    return file;
  }

  /// A stable file name for one run, computed once by the caller (from a
  /// timestamp captured at the start of that run) and passed to every
  /// [write] call the run makes. Sanitises [sourceKey] - which contains `:`
  /// and may contain other punctuation a Timeline Query's JSON key carries -
  /// into something every target filesystem accepts.
  static String fileNameFor(String sourceKey, DateTime at) {
    final safeKey = sourceKey.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    // A Timeline Query's executionKey carries every filter field plus every
    // included account id - long enough, with enough Accounts configured, to
    // threaten common filesystem path-length limits. Bound it rather than
    // writing a filename that can fail right as Execute is about to run.
    final boundedKey = safeKey.length > 80
        ? '${safeKey.substring(0, 60)}-${sourceKey.hashCode.toRadixString(16)}'
        : safeKey;
    final stamp = at.toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    return 'execute-$stamp-$boundedKey.json';
  }
}
