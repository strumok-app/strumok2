import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:content_suppliers_api/content_suppliers_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import '../../../app/widgets/refresh_sources_button.dart';
import '../../../app/widgets/side_sheet.dart';
import '../../../app/widgets/state_views.dart';
import '../../../core/localization.dart';
import '../../../core/logging/media_log.dart';
import '../../../core/platform/device_class.dart';
import '../../collection/presentation/collection_providers.dart';
import '../../details/presentation/details_providers.dart';
import '../../details/presentation/media_items_list.dart';
import '../domain/download_queue.dart';
import '../domain/download_task.dart';
import '../domain/offline_layout.dart';
import 'downloads_providers.dart';
import 'widgets/download_widgets.dart';

final _log = Logger('DownloadSheet');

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
    Widget step(String title, Widget body) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepHeader(title: title, onBack: _back),
        Expanded(child: body),
      ],
    );
    return PopScope(
      canPop: atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: selection != null
          // Draws its own header: the refresh button there belongs to the source list.
          ? _SourceList(details: _details, items: selection, onBack: atRoot ? null : _back)
          : switch (_step) {
              _Step.root => _options(items),
              _Step.sections => step(_isManga ? l10n.downloadsPickVolume : l10n.downloadsPickSeason, _sections(items)),
              _Step.items => step(
                _isManga ? l10n.downloadsPickChapters : l10n.downloadsPickEpisodes,
                _itemPicker(items),
              ),
            },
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

/// Step title with an optional back button and actions; the actions line up under the side sheet's close button.
class _StepHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onBack;
  final List<Widget> actions;

  const _StepHeader({required this.title, this.onBack, this.actions = const []});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(onBack == null ? 16 : 4, 0, 12, 0),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              key: const ValueKey('download-back'),
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const Icon(Icons.arrow_back),
              onPressed: onBack,
            ),
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          ...actions,
        ],
      ),
    ),
  );
}

/// Downloadable sources and subtitle alternatives of the first selected item, in priority order (spec-08 §8.2).
class _SourceList extends ConsumerStatefulWidget {
  final ContentDetails details;
  final List<ContentMediaItem> items;

  /// Null when there is no earlier step to go back to.
  final VoidCallback? onBack;

  const _SourceList({required this.details, required this.items, this.onBack});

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
    final List<ContentMediaItemSource> sources;
    try {
      sources = await (refresh ? item.refreshSources() : item.sources);
    } catch (e, st) {
      final details = widget.details;
      _log.warning(
        'Failed to load sources: ${describeContent(details.supplier, details.id, details.title)} '
        'item=${item.number} itemTitle="${item.title}"',
        e,
        st,
      );
      rethrow;
    }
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
      builder: (context, snapshot) {
        // A new future keeps the previous result in the snapshot: show the (re)load instead of stale sources.
        final loading = snapshot.connectionState == ConnectionState.waiting;
        final sources = loading ? null : snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StepHeader(
              title: l10n.downloadsChooseSource,
              onBack: widget.onBack,
              actions: [
                if (sources != null && sources.isNotEmpty) RefreshSourcesButton(onPressed: _busy ? null : _refresh),
              ],
            ),
            Expanded(
              child: switch (snapshot) {
                _ when loading => const Center(child: CircularProgressIndicator()),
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
                AsyncSnapshot(:final data?) => _picker(data),
                _ => const Center(child: CircularProgressIndicator()),
              },
            ),
          ],
        );
      },
    );
  }

  /// Video sources and subtitles in separate tabs; a single list when there are no subtitles to pick (manga too).
  Widget _picker(List<ContentMediaItemSource> sources) {
    final l10n = context.l10n;
    final videos = _priorityList(
      hint: l10n.downloadsSourcesHint,
      keyPrefix: 'download-source',
      sources: sources,
      picked: _picked,
      autofocus: true,
    );
    final download = Padding(
      padding: const EdgeInsets.all(16),
      child: FilledButton.icon(
        key: const ValueKey('download-start'),
        icon: const Icon(Icons.download_outlined),
        label: Text(l10n.detailsDownload),
        onPressed: _busy || _picked.isEmpty
            ? null
            : () => unawaited(
                _download([for (final name in _picked) sources.firstWhere((source) => source.description == name)]),
              ),
      ),
    );
    if (sources.first is! VideoMediaItemSource || _subtitles.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: videos),
          download,
        ],
      );
    }
    return DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar(
            tabs: [
              _tab(key: const ValueKey('download-tab-video'), label: l10n.downloadsVideo, count: _picked.length),
              _tab(
                key: const ValueKey('download-tab-subtitles'),
                label: l10n.downloadsSubtitles,
                count: _pickedSubtitles.length,
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                videos,
                _priorityList(
                  hint: l10n.downloadsSubtitleHint,
                  keyPrefix: 'download-subtitle',
                  sources: _subtitles,
                  picked: _pickedSubtitles,
                ),
              ],
            ),
          ),
          download,
        ],
      ),
    );
  }

  /// Tab label with the number of picks, so picks in the other tab are not forgotten.
  Widget _tab({required Key key, required String label, required int count}) {
    final colors = Theme.of(context).colorScheme;
    return Tab(
      key: key,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
          if (count > 0) Badge.count(count: count, backgroundColor: colors.primary, textColor: colors.onPrimary),
        ],
      ),
    );
  }

  Widget _priorityList({
    required String hint,
    required String keyPrefix,
    required List<ContentMediaItemSource> sources,
    required List<String> picked,
    bool autofocus = false,
  }) => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(hint, style: Theme.of(context).textTheme.bodyMedium),
      ),
      for (final (index, source) in sources.indexed)
        _priorityTile(
          key: ValueKey('$keyPrefix-$index'),
          source: source,
          picked: picked,
          autofocus: autofocus && index == 0,
        ),
    ],
  );

  Widget _priorityTile({
    required Key key,
    required ContentMediaItemSource source,
    required List<String> picked,
    bool autofocus = false,
  }) {
    final priority = picked.indexOf(source.description);
    return ListTile(
      key: key,
      autofocus: autofocus,
      enabled: !_busy,
      selected: priority >= 0,
      leading: _icon(source),
      title: Text(context.sourceLabel(source)),
      trailing: priority >= 0 ? _PriorityBadge(priority + 1) : const Icon(Icons.check_box_outline_blank),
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

/// A ticked box showing the pick's priority (1 = highest), the same size as the unticked box it replaces.
class _PriorityBadge extends StatelessWidget {
  final int priority;

  const _PriorityBadge(this.priority);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: context.l10n.downloadsSourcePriority(priority),
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 24,
        child: Center(
          child: Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(3)),
            child: Text(
              '$priority',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onPrimary,
                fontWeight: FontWeight.bold,
                height: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
