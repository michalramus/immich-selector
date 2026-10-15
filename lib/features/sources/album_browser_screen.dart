import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../review/image_providers.dart';
import '../review/review_screen.dart';
import 'album.dart';
import 'album_sort.dart';
import 'source.dart';
import 'sources_providers.dart';

/// Browsing the Albums the configured Accounts can see, and starting a
/// Review Session over one.
class AlbumBrowserScreen extends ConsumerStatefulWidget {
  const AlbumBrowserScreen({super.key});

  @override
  ConsumerState<AlbumBrowserScreen> createState() => _AlbumBrowserScreenState();
}

class _AlbumBrowserScreenState extends ConsumerState<AlbumBrowserScreen> {
  final _searchController = TextEditingController();
  bool _searching = false;
  String _query = '';

  // Same defaults Immich's web Album list opens with.
  AlbumSortBy _sortBy = AlbumSortBy.mostRecentPhoto;
  SortOrder _sortOrder = SortOrder.desc;
  AlbumGroupBy _groupBy = AlbumGroupBy.year;
  SortOrder _groupOrder = SortOrder.desc;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _startSearch() => setState(() => _searching = true);

  void _stopSearch() => setState(() {
    _searching = false;
    _query = '';
    _searchController.clear();
  });

  // Matches Immich's `handleChangeSortBy`/`handleChangeGroupBy` — see
  // nextOrder's doc comment for the flip-or-reset rule itself.
  void _chooseSort(AlbumSortBy sortBy) => setState(() {
    _sortOrder = nextOrder(
      selected: sortBy,
      current: _sortBy,
      currentOrder: _sortOrder,
      defaultOrderFor: (o) => o.defaultOrder,
    );
    _sortBy = sortBy;
  });

  void _chooseGroup(AlbumGroupBy groupBy) => setState(() {
    _groupOrder = nextOrder(
      selected: groupBy,
      current: _groupBy,
      currentOrder: _groupOrder,
      defaultOrderFor: (o) => o.defaultOrder,
    );
    _groupBy = groupBy;
  });

  @override
  Widget build(BuildContext context) {
    final albums = ref.watch(albumListProvider);

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                key: const Key('album-search-field'),
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search Albums',
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _query = value),
              )
            : const Text('Albums'),
        actions: [
          PopupMenuButton<AlbumSortBy>(
            key: const Key('album-sort-menu'),
            tooltip: 'Sort albums by...',
            icon: Icon(
              _sortOrder == SortOrder.desc
                  ? Icons.arrow_downward
                  : Icons.arrow_upward,
            ),
            onSelected: _chooseSort,
            itemBuilder: (context) => AlbumSortBy.values
                .map(
                  (option) => CheckedPopupMenuItem(
                    value: option,
                    checked: option == _sortBy,
                    child: Text(option.label),
                  ),
                )
                .toList(),
          ),
          PopupMenuButton<AlbumGroupBy>(
            key: const Key('album-group-menu'),
            tooltip: 'Group albums by...',
            icon: const Icon(Icons.folder_outlined),
            onSelected: _chooseGroup,
            itemBuilder: (context) => AlbumGroupBy.values
                .map(
                  (option) => CheckedPopupMenuItem(
                    value: option,
                    checked: option == _groupBy,
                    enabled: !option.isDisabledFor(_sortBy),
                    child: Text(option.label),
                  ),
                )
                .toList(),
          ),
          IconButton(
            key: Key(_searching ? 'album-search-close' : 'album-search-open'),
            icon: Icon(_searching ? Icons.close : Icons.search),
            tooltip: _searching ? 'Close search' : 'Search Albums',
            onPressed: _searching ? _stopSearch : _startSearch,
          ),
        ],
      ),
      body: switch (albums) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) => _AlbumList(
          albums: value,
          query: _query,
          sortBy: _sortBy,
          sortOrder: _sortOrder,
          // Year grouping falls back to None while disabled, without
          // forgetting the Reviewer's choice for when it's valid again —
          // matches Immich's `getSelectedAlbumGroupOption`.
          groupBy: _groupBy.isDisabledFor(_sortBy)
              ? AlbumGroupBy.none
              : _groupBy,
          groupOrder: _groupOrder,
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _AlbumList extends StatelessWidget {
  const _AlbumList({
    required this.albums,
    required this.query,
    required this.sortBy,
    required this.sortOrder,
    required this.groupBy,
    required this.groupOrder,
  });

  final List<Album> albums;
  final String query;
  final AlbumSortBy sortBy;
  final SortOrder sortOrder;
  final AlbumGroupBy groupBy;
  final SortOrder groupOrder;

  @override
  Widget build(BuildContext context) {
    final trimmed = query.trim().toLowerCase();
    final filtered = trimmed.isEmpty
        ? albums
        : albums
              .where((album) => album.name.toLowerCase().contains(trimmed))
              .toList();

    if (albums.isEmpty) {
      return const Center(child: Text('No Albums found.'));
    }
    if (filtered.isEmpty) {
      return Center(child: Text('No Albums match "$query".'));
    }

    final groups =
        groupAlbums(
              filtered,
              groupBy: groupBy,
              order: groupOrder,
              currentSortBy: sortBy,
            )
            .map(
              (group) => AlbumGroup(
                id: group.id,
                name: group.name,
                albums: sortAlbums(
                  group.albums,
                  sortBy: sortBy,
                  order: sortOrder,
                ),
              ),
            )
            .toList();

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: groups.length,
      itemBuilder: (context, index) => _AlbumGroupSection(group: groups[index]),
    );
  }
}

class _AlbumGroupSection extends StatelessWidget {
  const _AlbumGroupSection({required this.group});

  final AlbumGroup group;

  @override
  Widget build(BuildContext context) {
    // AlbumGroupBy.none always yields one group named "Albums" - showing
    // that as a header would just be noise, not information.
    final showHeader = group.id != 'albums';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHeader)
          Padding(
            padding: const EdgeInsets.only(bottom: 8, top: 4),
            child: Text(
              group.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ...group.albums.map((album) => _AlbumCard(album: album)),
      ],
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({required this.album});

  final Album album;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AlbumThumbnail(album: album),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  album.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text('${album.assetCount} Assets · ${_dateRange(album)}'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: album.owners
                      .map(
                        (owner) => Chip(
                          avatar: owner.hasAccount
                              ? null
                              : const Icon(Icons.lock_outline, size: 16),
                          label: Text(
                            '${owner.displayName} (${owner.assetCount})',
                          ),
                        ),
                      )
                      .toList(),
                ),
                // Unmissable, not a hover-only tooltip: the Reviewer needs to
                // see this before starting a Session, not discover it mid-review.
                if (album.hasLockedOwner)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Missing an Account for: '
                      '${album.owners.where((o) => !o.hasAccount).map((o) => o.displayName).join(', ')}. '
                      'Their Assets can be reviewed but never deleted.',
                      key: const Key('locked-owner-warning'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ReviewScreen(source: AlbumSource(album)),
                      ),
                    ),
                    child: const Text('Start Review'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  String _dateRange(Album album) {
    final start = album.startDate;
    final end = album.endDate;
    if (start == null && end == null) return 'no dated Assets';
    if (start == null) return 'until ${formatDate(end!)}';
    if (end == null) return 'from ${formatDate(start)}';
    return '${formatDate(start)} – ${formatDate(end)}';
  }
}

/// An Album's representative thumbnail, or a placeholder when it has none
/// (an empty Album) or hasn't loaded yet.
class _AlbumThumbnail extends ConsumerWidget {
  const _AlbumThumbnail({required this.album});

  final Album album;

  static const _size = 64.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assetId = album.thumbnailAssetId;
    if (assetId == null) return const _ThumbnailPlaceholder();

    final thumbnail = ref.watch(
      thumbnailProvider(album.viewingAccountId, assetId),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: switch (thumbnail) {
        AsyncData(:final value) => Image.memory(
          Uint8List.fromList(value),
          width: _size,
          height: _size,
          fit: BoxFit.cover,
        ),
        _ => const _ThumbnailPlaceholder(),
      },
    );
  }
}

class _ThumbnailPlaceholder extends StatelessWidget {
  const _ThumbnailPlaceholder();

  @override
  Widget build(BuildContext context) => Container(
    width: _AlbumThumbnail._size,
    height: _AlbumThumbnail._size,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Icon(Icons.photo_album_outlined),
  );
}
