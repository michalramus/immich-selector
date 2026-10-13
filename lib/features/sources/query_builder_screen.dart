import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../core/immich/immich_asset.dart';
import '../accounts/account.dart';
import '../accounts/accounts_providers.dart';
import '../review/review_screen.dart';
import 'source.dart';
import 'sources_providers.dart';
import 'timeline_query.dart';

enum _DateMode { allTime, year, month, custom }

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// Building a Timeline Query - the second Source (CONTEXT.md) - and starting
/// a Review Session over it.
class QueryBuilderScreen extends ConsumerStatefulWidget {
  const QueryBuilderScreen({super.key});

  @override
  ConsumerState<QueryBuilderScreen> createState() =>
      _QueryBuilderScreenState();
}

class _QueryBuilderScreenState extends ConsumerState<QueryBuilderScreen> {
  _DateMode _dateMode = _DateMode.allTime;
  int _year = DateTime.now().year;
  int _month = DateTime.now().month;
  DateTimeRange? _customRange;

  bool _sortDescending = false;
  bool? _inAnyAlbum;
  AssetType? _mediaType;
  bool _includeArchived = false;
  bool _unratedOnly = false;
  bool? _hasPeople;
  bool? _favorite;

  final _minSizeController = TextEditingController();
  SizeUnit _sizeUnit = SizeUnit.mb;

  // Typing a size is the one control here fired on every keystroke rather
  // than a discrete submit/tap - without a debounce, each keystroke would
  // fire one search per selected Account for the live match count.
  Timer? _minSizeDebounce;

  // Persistent (not rebuilt-per-frame) so typing in them survives a sibling
  // control's setState - a controller recreated every build would otherwise
  // discard whatever the Reviewer was mid-typing.
  final _yearFieldController = TextEditingController();
  final _monthYearFieldController = TextEditingController();

  /// Which Accounts this query covers. Null until the Account list has
  /// loaded at least once - seeded to "every configured Account" the first
  /// time it arrives, then left alone so the Reviewer's own deselections
  /// survive later rebuilds.
  Set<String>? _selectedAccountIds;

  @override
  void initState() {
    super.initState();
    _monthYearFieldController.text = '$_year';
  }

  @override
  void dispose() {
    _minSizeDebounce?.cancel();
    _minSizeController.dispose();
    _yearFieldController.dispose();
    _monthYearFieldController.dispose();
    super.dispose();
  }

  /// Sets [_year] and keeps every field that displays it in sync, regardless
  /// of which one the Reviewer actually typed into - a year chosen in Year
  /// mode must still show correctly if the Reviewer then switches to Month
  /// mode, and vice versa.
  void _setYear(int year, {bool clearYearField = false}) => setState(() {
    _year = year;
    _monthYearFieldController.text = '$year';
    if (clearYearField) {
      _yearFieldController.clear();
    } else {
      _yearFieldController.text = '$year';
    }
  });

  /// Restarts a short debounce before rebuilding - typing a size fires on
  /// every keystroke, and without this each one would fire a fresh match-
  /// count search per selected Account.
  void _debounceMinSizeChange() {
    _minSizeDebounce?.cancel();
    _minSizeDebounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() {});
    });
  }

  TimelineQuery _buildQuery(List<String> accountIds) {
    final minFileSizeBytes = parseFileSizeBytes(
      _minSizeController.text,
      _sizeUnit,
    );
    return switch (_dateMode) {
      _DateMode.allTime => TimelineQuery(
        accountIds: accountIds,
        inAnyAlbum: _inAnyAlbum,
        mediaType: _mediaType,
        includeArchived: _includeArchived,
        unratedOnly: _unratedOnly,
        hasPeople: _hasPeople,
        minFileSizeBytes: minFileSizeBytes,
        favorite: _favorite,
        sortDescending: _sortDescending,
      ),
      _DateMode.year => TimelineQuery.year(
        _year,
        accountIds: accountIds,
        inAnyAlbum: _inAnyAlbum,
        mediaType: _mediaType,
        includeArchived: _includeArchived,
        unratedOnly: _unratedOnly,
        hasPeople: _hasPeople,
        minFileSizeBytes: minFileSizeBytes,
        favorite: _favorite,
        sortDescending: _sortDescending,
      ),
      _DateMode.month => TimelineQuery.month(
        _year,
        _month,
        accountIds: accountIds,
        inAnyAlbum: _inAnyAlbum,
        mediaType: _mediaType,
        includeArchived: _includeArchived,
        unratedOnly: _unratedOnly,
        hasPeople: _hasPeople,
        minFileSizeBytes: minFileSizeBytes,
        favorite: _favorite,
        sortDescending: _sortDescending,
      ),
      _DateMode.custom => switch (_customRange) {
        null => TimelineQuery(
          accountIds: accountIds,
          inAnyAlbum: _inAnyAlbum,
          mediaType: _mediaType,
          includeArchived: _includeArchived,
          unratedOnly: _unratedOnly,
          hasPeople: _hasPeople,
          minFileSizeBytes: minFileSizeBytes,
          favorite: _favorite,
          sortDescending: _sortDescending,
        ),
        final range => TimelineQuery.range(
          range.start,
          range.end,
          accountIds: accountIds,
          inAnyAlbum: _inAnyAlbum,
          mediaType: _mediaType,
          includeArchived: _includeArchived,
          unratedOnly: _unratedOnly,
          hasPeople: _hasPeople,
          minFileSizeBytes: minFileSizeBytes,
          favorite: _favorite,
          sortDescending: _sortDescending,
        ),
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Timeline Query')),
      body: switch (accounts) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) => _buildBody(context, value),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _buildBody(BuildContext context, List<Account> accounts) {
    _selectedAccountIds ??= accounts.map((a) => a.id).toSet();
    final knownIds = accounts.map((a) => a.id).toSet();
    // An Account removed elsewhere should drop out of a stale selection too.
    final selected = _selectedAccountIds!.intersection(knownIds);
    final query = _buildQuery(selected.toList());

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Date range'),
          _dateModeControl(),
          const SizedBox(height: 8),
          _dateModeDetail(),
          const SizedBox(height: 16),

          _sectionLabel('Sort order'),
          SegmentedButton<bool>(
            key: const Key('query-sort-order'),
            segments: const [
              ButtonSegment(value: false, label: Text('Oldest first')),
              ButtonSegment(value: true, label: Text('Newest first')),
            ],
            selected: {_sortDescending},
            onSelectionChanged: (s) =>
                setState(() => _sortDescending = s.first),
          ),
          const SizedBox(height: 16),

          _sectionLabel('Album membership'),
          SegmentedButton<bool?>(
            key: const Key('query-album-membership'),
            segments: const [
              ButtonSegment(value: null, label: Text('Any')),
              ButtonSegment(value: true, label: Text('In an Album')),
              ButtonSegment(value: false, label: Text('Not in any Album')),
            ],
            selected: {_inAnyAlbum},
            onSelectionChanged: (s) => setState(() => _inAnyAlbum = s.first),
          ),
          const SizedBox(height: 16),

          _sectionLabel('Media type'),
          SegmentedButton<AssetType?>(
            key: const Key('query-media-type'),
            segments: const [
              ButtonSegment(value: null, label: Text('Any')),
              ButtonSegment(value: AssetType.image, label: Text('Photos')),
              ButtonSegment(value: AssetType.video, label: Text('Videos')),
            ],
            selected: {_mediaType},
            onSelectionChanged: (s) => setState(() => _mediaType = s.first),
          ),
          const SizedBox(height: 16),

          SwitchListTile(
            key: const Key('query-include-archived'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Include archived Assets'),
            value: _includeArchived,
            onChanged: (v) => setState(() => _includeArchived = v),
          ),
          SwitchListTile(
            key: const Key('query-unrated-only'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Unrated only'),
            value: _unratedOnly,
            onChanged: (v) => setState(() => _unratedOnly = v),
          ),
          const SizedBox(height: 8),

          _sectionLabel('Has recognised people'),
          SegmentedButton<bool?>(
            key: const Key('query-has-people'),
            segments: const [
              ButtonSegment(value: null, label: Text('Any')),
              ButtonSegment(value: true, label: Text('Has people')),
              ButtonSegment(value: false, label: Text('No people')),
            ],
            selected: {_hasPeople},
            onSelectionChanged: (s) => setState(() => _hasPeople = s.first),
          ),
          const SizedBox(height: 16),

          _sectionLabel('Favourite'),
          SegmentedButton<bool?>(
            key: const Key('query-favorite'),
            segments: const [
              ButtonSegment(value: null, label: Text('Any')),
              ButtonSegment(value: true, label: Text('Favourites only')),
              ButtonSegment(value: false, label: Text('Exclude favourites')),
            ],
            selected: {_favorite},
            onSelectionChanged: (s) => setState(() => _favorite = s.first),
          ),
          const SizedBox(height: 16),

          _sectionLabel('Minimum file size'),
          Row(
            children: [
              SizedBox(
                width: 120,
                child: TextField(
                  key: const Key('query-min-size-field'),
                  controller: _minSizeController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(hintText: 'e.g. 500'),
                  onChanged: (_) => _debounceMinSizeChange(),
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<SizeUnit>(
                key: const Key('query-min-size-unit'),
                segments: const [
                  ButtonSegment(value: SizeUnit.mb, label: Text('MB')),
                  ButtonSegment(value: SizeUnit.gb, label: Text('GB')),
                ],
                selected: {_sizeUnit},
                onSelectionChanged: (s) =>
                    setState(() => _sizeUnit = s.first),
              ),
            ],
          ),
          const SizedBox(height: 16),

          _sectionLabel('Accounts'),
          ...accounts.map(
            (account) => CheckboxListTile(
              key: Key('query-account-${account.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(account.displayName),
              value: selected.contains(account.id),
              onChanged: (checked) => setState(() {
                final next = {..._selectedAccountIds!};
                if (checked ?? false) {
                  next.add(account.id);
                } else {
                  next.remove(account.id);
                }
                _selectedAccountIds = next;
              }),
            ),
          ),
          const SizedBox(height: 16),

          _MatchCount(query: query),
          const SizedBox(height: 16),

          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              key: const Key('query-start-review'),
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ReviewScreen(source: TimelineQuerySource(query)),
                      ),
                    ),
              child: const Text('Start Review'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.bold)),
  );

  Widget _dateModeControl() => SegmentedButton<_DateMode>(
    key: const Key('query-date-mode'),
    segments: const [
      ButtonSegment(value: _DateMode.allTime, label: Text('All time')),
      ButtonSegment(value: _DateMode.year, label: Text('Year')),
      ButtonSegment(value: _DateMode.month, label: Text('Month')),
      ButtonSegment(value: _DateMode.custom, label: Text('Custom range')),
    ],
    selected: {_dateMode},
    onSelectionChanged: (s) => setState(() => _dateMode = s.first),
  );

  Widget _dateModeDetail() {
    switch (_dateMode) {
      case _DateMode.allTime:
        return const SizedBox.shrink();
      case _DateMode.year:
        return _yearPicker();
      case _DateMode.month:
        return _monthPicker();
      case _DateMode.custom:
        return _customRangePicker();
    }
  }

  Widget _yearPicker() {
    final now = DateTime.now().year;
    final recentYears = List.generate(6, (i) => now - i);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final year in recentYears)
          ChoiceChip(
            key: Key('query-year-chip-$year'),
            label: Text('$year'),
            selected: _year == year,
            onSelected: (_) => _setYear(year, clearYearField: true),
          ),
        SizedBox(
          width: 100,
          child: TextField(
            key: const Key('query-year-field'),
            decoration: const InputDecoration(hintText: 'Other year'),
            keyboardType: TextInputType.number,
            controller: _yearFieldController,
            onSubmitted: (text) {
              final parsed = int.tryParse(text.trim());
              if (parsed != null) _setYear(parsed);
            },
          ),
        ),
      ],
    );
  }

  Widget _monthPicker() => Row(
    children: [
      SizedBox(
        width: 100,
        child: TextField(
          key: const Key('query-month-year-field'),
          decoration: const InputDecoration(labelText: 'Year'),
          keyboardType: TextInputType.number,
          controller: _monthYearFieldController,
          onSubmitted: (text) {
            final parsed = int.tryParse(text.trim());
            if (parsed != null) _setYear(parsed);
          },
        ),
      ),
      const SizedBox(width: 12),
      DropdownButton<int>(
        key: const Key('query-month-dropdown'),
        value: _month,
        items: [
          for (var m = 1; m <= 12; m++)
            DropdownMenuItem(value: m, child: Text(_monthNames[m - 1])),
        ],
        onChanged: (m) {
          if (m != null) setState(() => _month = m);
        },
      ),
    ],
  );

  Widget _customRangePicker() => Row(
    children: [
      OutlinedButton(
        key: const Key('query-custom-range-button'),
        onPressed: () async {
          final picked = await showDateRangePicker(
            context: context,
            firstDate: DateTime(1990),
            lastDate: DateTime.now(),
            initialDateRange: _customRange,
          );
          if (picked != null) setState(() => _customRange = picked);
        },
        child: const Text('Choose range'),
      ),
      const SizedBox(width: 12),
      if (_customRange case final range?)
        Text('${formatDate(range.start)} – ${formatDate(range.end)}'),
    ],
  );
}

/// The total match count [query] would find, summed across every included
/// Account, shown before the Review Session starts (CONTEXT.md).
class _MatchCount extends ConsumerWidget {
  const _MatchCount({required this.query});

  final TimelineQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (query.accountIds.isEmpty) {
      return const Text(
        'Select at least one Account.',
        key: Key('query-match-count'),
      );
    }

    final preview = ref.watch(timelineQueryPreviewProvider(query));
    return switch (preview) {
      AsyncError(:final error) => Text(
        'Could not get a match count: $error',
        key: const Key('query-match-count'),
      ),
      AsyncData(:final value) => Text(
        '${value.values.fold(0, (a, b) => a + b)} matching Assets',
        key: const Key('query-match-count'),
      ),
      _ => const Row(
        key: Key('query-match-count'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 8),
          Text('Counting matches…'),
        ],
      ),
    };
  }
}
