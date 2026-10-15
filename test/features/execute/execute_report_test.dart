import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/execute/execute_report.dart';

ExecuteReportEntry _entry({
  ExecuteOutcome outcome = ExecuteOutcome.pending,
  String? failureReason,
}) => ExecuteReportEntry(
  assetId: 'asset-1',
  ownerId: 'owner-1',
  ownerName: 'Alice',
  filename: 'IMG_0001.jpg',
  capturedAt: DateTime(2026, 1, 2, 3, 4, 5),
  outcome: outcome,
  failureReason: failureReason,
);

Map<String, Object?> _readJson(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

void main() {
  test('toJson/fromJson round-trips a report, including a failure reason', () {
    final report = ExecuteReport(
      generatedAt: DateTime(2026, 1, 1, 12),
      sourceTitle: 'My Album',
      sourceKey: 'album:abc',
      dryRun: false,
      entries: [
        _entry(outcome: ExecuteOutcome.deleted),
        _entry(outcome: ExecuteOutcome.failed, failureReason: 'server said no'),
        _entry(outcome: ExecuteOutcome.locked),
      ],
    );

    final roundTripped = ExecuteReport.fromJson(report.toJson());

    expect(roundTripped.generatedAt, report.generatedAt);
    expect(roundTripped.sourceTitle, report.sourceTitle);
    expect(roundTripped.sourceKey, report.sourceKey);
    expect(roundTripped.dryRun, report.dryRun);
    expect(roundTripped.entries, report.entries);
  });

  test(
    'withOutcome replaces the outcome and reason, keeping everything else',
    () {
      final entry = _entry();
      final updated = entry.withOutcome(
        ExecuteOutcome.failed,
        failureReason: 'oops',
      );

      expect(updated.assetId, entry.assetId);
      expect(updated.outcome, ExecuteOutcome.failed);
      expect(updated.failureReason, 'oops');
    },
  );

  test("withEntries replaces entries, keeping the report's own fields", () {
    final report = ExecuteReport(
      generatedAt: DateTime(2026, 1, 1),
      sourceTitle: 'Title',
      sourceKey: 'album:abc',
      dryRun: true,
      entries: const [],
    );
    final updated = report.withEntries([_entry()]);

    expect(updated.generatedAt, report.generatedAt);
    expect(updated.dryRun, report.dryRun);
    expect(updated.entries, [_entry()]);
  });

  group('ExecuteReportWriter', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('execute_report_test');
    });
    tearDown(() => dir.delete(recursive: true));

    test('writes a report file under the given directory and name', () async {
      final writer = ExecuteReportWriter(dir);
      final report = ExecuteReport(
        generatedAt: DateTime(2026, 1, 1),
        sourceTitle: 'Title',
        sourceKey: 'album:abc',
        dryRun: true,
        entries: [_entry()],
      );

      final file = await writer.write(report, 'execute-test.json');

      expect(file.path, '${dir.path}/execute-test.json');
      expect(file.existsSync(), isTrue);
      expect(ExecuteReport.fromJson(_readJson(file)).sourceKey, 'album:abc');
    });

    test(
      'writing the same fileName twice overwrites rather than duplicates',
      () async {
        final writer = ExecuteReportWriter(dir);
        final before = ExecuteReport(
          generatedAt: DateTime(2026, 1, 1),
          sourceTitle: 'Title',
          sourceKey: 'album:abc',
          dryRun: false,
          entries: [_entry(outcome: ExecuteOutcome.pending)],
        );
        final after = before.withEntries([
          _entry(outcome: ExecuteOutcome.deleted),
        ]);

        await writer.write(before, 'execute-run.json');
        await writer.write(after, 'execute-run.json');

        expect(dir.listSync().whereType<File>(), hasLength(1));
        final written = ExecuteReport.fromJson(
          _readJson(File('${dir.path}/execute-run.json')),
        );
        expect(written.entries.single.outcome, ExecuteOutcome.deleted);
      },
    );

    test('fileNameFor is stable for the same key and timestamp', () {
      final at = DateTime(2026, 1, 2, 3, 4, 5);
      expect(
        ExecuteReportWriter.fileNameFor('album:abc', at),
        ExecuteReportWriter.fileNameFor('album:abc', at),
      );
    });

    test('fileNameFor bounds a long source key rather than writing an '
        'unbounded filename', () {
      final accountIds = List.generate(
        10,
        (i) => '11111111-1111-1111-1111-${i.toString().padLeft(12, '0')}',
      );
      final longKey =
          'query:${jsonEncode({'takenAtFrom': '2024-01-01T00:00:00.000', 'takenAtTo': '2025-01-01T00:00:00.000', 'accountIds': accountIds})}';

      final name = ExecuteReportWriter.fileNameFor(
        longKey,
        DateTime(2026, 1, 1),
      );

      expect(name.length, lessThan(150));
      expect(name, matches(RegExp(r'^[A-Za-z0-9._-]+\.json$')));
    });

    test('fileNameFor sanitises punctuation out of the source key', () {
      final name = ExecuteReportWriter.fileNameFor(
        'query:{"a":1}',
        DateTime(2026, 1, 1),
      );
      expect(name, isNot(contains(':')));
      expect(name, isNot(contains('"')));
      expect(name, isNot(contains('{')));
    });
  });
}
