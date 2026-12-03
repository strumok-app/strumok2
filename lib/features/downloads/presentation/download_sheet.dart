import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:content_suppliers_api/content_suppliers_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/widgets/refresh_sources_button.dart';
import '../../../app/widgets/side_sheet.dart';
import '../../../app/widgets/state_views.dart';
import '../../../core/localization.dart';
import '../../../core/platform/device_class.dart';
import '../../collection/presentation/collection_providers.dart';
import '../../details/presentation/details_providers.dart';
import '../../details/presentation/media_items_list.dart';
import '../domain/download_queue.dart';
import '../domain/download_task.dart';
import '../domain/offline_layout.dart';
import 'downloads_providers.dart';
import 'widgets/download_widgets.dart';

Future<void> showDownloadSheet(BuildContext context, ContentDetails details) => showSideSheet(
  context,
  title: context.l10n.detailsDownload,
  builder: (_) => DownloadSheet(details: details),
);

/// What to download (spec-08 §8.1–8.2): everything, a season/volume or any picked items; then the source(s) in
/// priority order.
/// A group of items downloads one at a time in order; each item gets a preferred source, falling back by language.
class DownloadSheet extends ConsumerStatefulWidget {
  final ContentDetails details;

  const DownloadSheet({super.key, required this.details});

  @override
  ConsumerState<DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends ConsumerState<DownloadSheet> {
  List<ContentMediaItem>? _selection;
  var _step = _Step.root;

  /// Root row to focus when coming back to the root.
  _Step? _returnedFrom;

  /// Item numbers marked in the item picker; kept when coming back from the sources.
  final _marked = <int>{};

  /// Index of the last toggled item: the start of a Shift+click range.
  int? _anchor;

  ContentDetails get _details => widget.details;

  bool get _isManga => _details.mediaType == MediaType.manga;

  void _open(_Step step) => setState(() => _step = step);

  void _select(List<ContentMediaItem> items) => setState(() => _selection = items);

  /// Back from the sources to the list they were chosen in, otherwise to the root.
  void _back() => setState(() {
    if (_selection != null) {
      _selection = null;
    } else {
      _returnedFrom = _step;
      _step = _Step.root;
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = mediaItemsProvider(_details.supplier, _details.id);
    return switch (ref.watch(provider)) {
      AsyncData(:final value) when value.isEmpty => EmptyStateView(icon: Icons.list, message: l10n.rowEmpty),
      AsyncData(:final value) => _steps(value),
      AsyncError(isLoading: false) => LoadErrorView(autofocus: true, onRetry: () => ref.invalidate(provider)),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }

  Widget _steps(List<ContentMediaItem> items) {
    final l10n = context.l10n;
    final single = items.length == 1;
    final selection = _selection ?? (single ? items : null);
    final atRoot = (selection == null && _step == _Step.root) || single;
    final Widget body;
    final String title;
    if (selection != null) {
      body = _SourceList(details: _details, items: selection);
      title = l10n.downloadsChooseSource;
    } else {
      switch (_step) {
        case _Step.root:
          body = _options(items);
          title = '';
        case _Step.sections:
          body = _sections(items);
          title = _isManga ? l10n.downloadsPickVolume : l10n.downloadsPickSeason;
        case _Step.items:
          body = _itemPicker(items);
          title = _isManga ? l10n.downloadsPickChapters : l10n.downloadsPickEpisodes;
      }
    }
    return PopScope(
      canPop: atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: atRoot
          ? body
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  key: const ValueKey('download-back'),
                  leading: const Icon(Icons.arrow_back),
                  title: Text(title, style: Theme.of(context).textTheme.titleMedium),
                  onTap: _back,
                ),
                Expanded(child: body),
              ],
            ),
    );
  }

  String _count(int count) => _isManga ? context.l10n.downloadsChapters(count) : context.l10n.downloadsEpisodes(count);

  /// Everything, a season/volume (sub-list, when there are several) or a single item.
  Widget _options(List<ContentMediaItem> items) {
    final l10n = context.l10n;
    final hasSections = groupBySection(items).length > 1;
    return ListView(
      children: [
        ListTile(
          key: const ValueKey('download-all'),
          autofocus: _returnedFrom == null,
          leading: const Icon(Icons.download_for_offline_outlined),
          title: Text(l10n.downloadsAll),
          subtitle: Text(_count(items.length)),
          onTap: () => _select(items),
        ),
        if (hasSections)
          ListTile(
            key: const ValueKey('download-sections'),
            autofocus: _returnedFrom == _Step.sections,
            leading: const Icon(Icons.playlist_add),
            title: Text(_isManga ? l10n.downloadsPickVolume : l10n.downloadsPickSeason),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(_Step.sections),
          ),
        ListTile(
          key: const ValueKey('download-pick'),
          autofocus: _returnedFrom == _Step.items,
          leading: const Icon(Icons.format_list_bulleted),
          title: Text(_isManga ? l10n.downloadsPickChapters : l10n.downloadsPickEpisodes),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(_Step.items),
        ),
      ],
    );
  }

  /// Toggles [item]; with Shift held, marks every item from the last toggled one up to [item] (across sections).
  void _mark(List<ContentMediaItem> items, ContentMediaItem item) => setState(() {
    final index = items.indexOf(item);
    final anchor = _anchor;
    if (anchor != null && HardwareKeyboard.instance.isShiftPressed) {
      _marked.addAll([for (final marked in items.sublist(min(anchor, index), max(anchor, index) + 1)) marked.number]);
    } else if (!_marked.remove(item.number)) {
      _marked.add(item.number);
    }
    _anchor = index;
  });

  /// Any number of items, marked one by one (or as a range on desktop), then confirmed with "Next".
  Widget _itemPicker(List<ContentMediaItem> items) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final collection = ref.watch(collectionItemProvider(_details.supplier, _details.id));
    final marked = [
      for (final item in items)
        if (_marked.contains(item.number)) item,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ref.watch(deviceClassProvider) == DeviceClass.desktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(l10n.downloadsRangeHint, style: theme.textTheme.bodySmall),
          ),
        Expanded(
          child: MediaItemsList(
            items: items,
            mediaType: _details.mediaType,
            positions: collection?.positions ?? const {},
            currentItem: collection?.currentItem,
            onSelected: (item) => _mark(items, item),
            trailing: (item) => _checkbox(items, item),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            spacing: 16,
            children: [
              Expanded(child: Text(_count(marked.length), style: theme.textTheme.bodyMedium)),
              FilledButton.icon(
                key: const ValueKey('download-picked'),
                icon: const Icon(Icons.arrow_forward),
                label: Text(l10n.downloadsNext),
                onPressed: marked.isEmpty ? null : () => _select(marked),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Not focusable: on TV the tile itself toggles; with touch or a mouse the box is part of the tap target.
  Widget _checkbox(List<ContentMediaItem> items, ContentMediaItem item) {
    final checked = _marked.contains(item.number);
    final colors = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _mark(items, item),
      child: Semantics(
        checked: checked,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Icon(
            checked ? Icons.check_box : Icons.check_box_outline_blank,
            color: checked ? colors.primary : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _sections(List<ContentMediaItem> items) => ListView(
    children: [
      for (final (index, (section, sectionItems)) in groupBySection(items).indexed)
        ListTile(
          key: ValueKey('download-section-$index'),
          autofocus: index == 0,
          leading: const Icon(Icons.playlist_add),
          title: Text(section == null || section.isEmpty ? '${index + 1}' : section),
          subtitle: Text(_count(sectionItems.length)),
          onTap: () => _select(sectionItems),
        ),
    ],
  );
}

enum _Step { root, sections, items }

/// Downloadable sources and subtitle alternatives of the first selected item, in priority order (spec-08 §8.2).
class _SourceList extends ConsumerStatefulWidget {
  final ContentDetails details;
  final List<ContentMediaItem> items;

  const _SourceList({required this.details, required this.items});

  @override
  ConsumerState<_SourceList> createState() => _SourceListState();
}

class _SourceListState extends ConsumerState<_SourceList> {
  late Future<List<ContentMediaItemSource>> _sources = _load();
  var _busy = false;

  /// Picked source descriptions, highest priority first.
  final _picked = <String>[];
  final _pickedSubtitles = <String>[];
  List<SubtitleMediaItemSource> _subtitles = const [];
  Map<String, ContentLanguage?> _subtitleLanguages = const {};

  /// [refresh] loads the sources again instead of using the cached ones (retry, refresh button).
  Future<List<ContentMediaItemSource>> _load({bool refresh = false}) async {
    final item = widget.items.first;
    final sources = await (refresh ? item.refreshSources() : item.sources);
    _subtitles = [
      for (final source in sources.whereType<SubtitleMediaItemSource>())
        if (!isLocalSource(source)) source,
    ];
    _subtitleLanguages = {for (final source in _subtitles) source.description: source.language};
    // Picks the refreshed list no longer offers would not resolve to a source.
    _picked.removeWhere((name) => !sources.any((source) => source.description == name && !isLocalSource(source)));
    _pickedSubtitles.removeWhere((name) => !_subtitleLanguages.containsKey(name));
    return [
      for (final source in sources)
        if ((source is VideoMediaItemSource || source is MangaMediaItemSource) && !isLocalSource(source)) source,
    ];
  }

  void _refresh() => setState(() {
    _sources = _load(refresh: true);
  });

  void _toggle(List<String> picked, String name) => setState(() {
    if (!picked.remove(name)) picked.add(name);
  });

  Future<void> _download(List<ContentMediaItemSource> sources) async {
    if (_busy) return;
    setState(() => _busy = true);
    final details = widget.details;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final l10n = context.l10n;
    final kind = _kind(sources.first);
    final subtitleNames = kind == FileKind.video ? List<String>.of(_pickedSubtitles) : <String>[];
    try {
      await ensureDownloadPermissions(context, ref);
      final folder = ref.read(downloadsFolderProvider).path;
      await ref.read(offlineStorageProvider).writeDetails(details.supplier, details.id, OfflineDetails.of(details));
      final requests = [
        for (final item in widget.items)
          DownloadRequest(
            supplier: details.supplier,
            contentId: details.id,
            itemIndex: item.number,
            title: details.title,
            // A movie's only item is often named like the movie itself.
            itemTitle: item.title == details.title ? '' : item.title,
            image: details.image,
            kind: kind,
            sourceNames: [for (final source in sources) source.description],
            sourceLanguages: {for (final source in sources) source.description: source.language},
            subtitleNames: subtitleNames,
            subtitleLanguages: {for (final name in subtitleNames) name: _subtitleLanguages[name]},
            root: folder,
          ),
      ];
      await ref.read(downloadTasksProvider.notifier).send(EnqueueDownloads(requests));
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.downloadsAdded(requests.length))));
    } on FileSystemException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.downloadsFailureStorage)));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return FutureBuilder(
      future: _sources,
      builder: (context, snapshot) => switch (snapshot) {
        // A new future keeps the previous result in the snapshot: show the (re)load instead of stale sources.
        AsyncSnapshot(connectionState: ConnectionState.waiting) => const Center(child: CircularProgressIndicator()),
        AsyncSnapshot(hasError: true) => LoadErrorView(autofocus: true, onRetry: _refresh),
        AsyncSnapshot(:final data?) when data.isEmpty => EmptyStateView(
          icon: Icons.download_outlined,
          message: l10n.downloadsNoSources,
          action: FilledButton.tonalIcon(
            autofocus: true,
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            label: Text(l10n.commonRefreshSources),
          ),
        ),
        AsyncSnapshot(:final data?) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              // Same end inset as the side sheet header: the icon lines up under the close button.
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.downloadsSourcesHint, style: Theme.of(context).textTheme.bodySmall)),
                  RefreshSourcesButton(onPressed: _busy ? null : _refresh),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final (index, source) in data.indexed)
                    _priorityTile(
                      key: ValueKey('download-source-$index'),
                      source: source,
                      picked: _picked,
                      autofocus: index == 0,
                    ),
                  if (data.first is VideoMediaItemSource && _subtitles.isNotEmpty) ...[
                    const Divider(),
                    ListTile(title: Text(l10n.downloadsSubtitles), subtitle: Text(l10n.downloadsSubtitleHint)),
                    for (final (index, subtitle) in _subtitles.indexed)
                      _priorityTile(
                        key: ValueKey('download-subtitle-$index'),
                        source: subtitle,
                        picked: _pickedSubtitles,
                      ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                key: const ValueKey('download-start'),
                icon: const Icon(Icons.download_outlined),
                label: Text(l10n.detailsDownload),
                onPressed: _busy || _picked.isEmpty
                    ? null
                    : () => unawaited(
                        _download([
                          for (final name in _picked) data.firstWhere((source) => source.description == name),
                        ]),
                      ),
              ),
            ),
          ],
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _priorityTile({
    required Key key,
    required ContentMediaItemSource source,
    required List<String> picked,
    bool autofocus = false,
  }) {
    final priority = picked.indexOf(source.description);
    final selected = priority >= 0;
    return ListTile(
      key: key,
      autofocus: autofocus,
      enabled: !_busy,
      selected: selected,
      leading: _icon(source),
      title: Text(context.sourceLabel(source)),
      subtitle: selected ? Text(context.l10n.downloadsSourcePriority(priority + 1)) : null,
      trailing: Icon(selected ? Icons.check_box : Icons.check_box_outline_blank),
      onTap: () => _toggle(picked, source.description),
    );
  }

  static FileKind _kind(ContentMediaItemSource source) =>
      source is MangaMediaItemSource ? FileKind.manga : FileKind.video;

  static Widget _icon(ContentMediaItemSource source) => Icon(switch (source) {
    MangaMediaItemSource() => Icons.menu_book_outlined,
    SubtitleMediaItemSource() => Icons.closed_caption_outlined,
    _ => Icons.movie_outlined,
  });
}
