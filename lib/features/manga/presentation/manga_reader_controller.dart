import 'package:content_suppliers_api/content_suppliers_api.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/localization.dart';
import '../../../core/logging/media_log.dart';
import '../../collection/domain/collection_item.dart';
import '../../collection/domain/progress.dart';
import '../../collection/presentation/collection_providers.dart';
import '../../details/presentation/details_providers.dart';
import '../../downloads/presentation/downloads_providers.dart';
import '../domain/manga_reader_state.dart';

part 'manga_reader_controller.g.dart';

final _log = Logger('MangaReaderController');

/// UI-agnostic reader (spec-07): loads chapters, translations and pages, remembers the chapter, translation and
/// page in the collection (spec-03 §3.3).
@riverpod
class MangaReaderController extends _$MangaReaderController {
  /// Incremented by every load; async steps of an older load stop when it changed.
  int _token = 0;
  int? _requestedItem;
  ContentDetails? _details;

  /// Chapter/translation picked for a title that is not in the collection (never persisted).
  CollectionItem? _untracked;

  @override
  MangaReaderState build(String supplier, String id) => MangaReaderState(supplier: supplier, id: id);

  /// [item] = number of a chapter picked explicitly; null resumes `currentItem` of the collection. Numbers are the
  /// collection keys; offline content lists only downloaded chapters, so they differ from list indexes there.
  Future<void> open({int? item}) async {
    final token = ++_token;
    _requestedItem = item;
    state = MangaReaderState(supplier: supplier, id: id, generation: state.generation);
    final request = '${describeContent(supplier, id)} item=${item ?? 'remembered'}';
    _log.info('Opening manga: $request');
    try {
      final details = await ref.read(contentDetailsProvider(supplier, id).future);
      final items = await ref.read(mediaItemsProvider(supplier, id).future);
      final collection = await ref.read(collectionItemsProvider.future);
      if (!_isCurrent(token)) return;

      _details = details;
      _untracked = null;
      state = state.copyWith(title: details.title, items: items);
      if (items.isEmpty) {
        _log.warning('No chapters: ${describeContent(supplier, id, details.title)}');
        state = state.copyWith(loading: false, failure: MangaReaderFailure.noPages);
        return;
      }
      final stored = collection[collectionItemKey(supplier, id)];
      final index = itemIndexOfNumber(items, item ?? stored?.currentItem ?? 0) ?? 0;
      await _openItem(token, index, restartCompleted: item != null);
    } catch (e, st) {
      _fail(token, 'Failed to load title: $request', e, st);
    }
  }

  /// Chapter picked from the list: a finished one starts over.
  Future<void> selectItem(int index) async {
    if (index < 0 || index >= state.items.length) return;
    await _openItem(++_token, index, restartCompleted: true);
  }

  Future<void> nextChapter() async {
    if (!state.hasNext) return;
    await _openItem(++_token, state.itemIndex + 1);
  }

  /// Opens the previous chapter at its last page, continuing backwards.
  Future<void> previousChapter() async {
    if (!state.hasPrevious) return;
    await _openItem(++_token, state.itemIndex - 1, fromEnd: true);
  }

  /// Switches the translation, staying on the same page number.
  Future<void> selectSource(int index) async {
    final current = state;
    if (index < 0 || index >= current.sources.length || (index == current.sourceIndex && current.ready)) return;
    final token = ++_token;
    state = current.copyWith(sourceIndex: index, pages: const [], loading: true, clearFailure: true);
    await _updateItem((item) => item.copyWith(currentSourceName: current.sources[index].description));
    await _loadPages(token, (count) => current.page.clamp(0, count - 1));
  }

  /// The view shows [page]; persisted when it changed (spec-03 §3.3).
  Future<void> setPage(int page) async {
    if (!state.ready || page == state.page || page < 0 || page >= state.pages.length) return;
    state = state.copyWith(page: page);
    await _saveProgress();
  }

  /// Reloads after a failure with freshly loaded translations and pages (links may have expired).
  Future<void> retry() async {
    final current = state;
    if (current.items.isEmpty) return open(item: _requestedItem);
    await refreshSources();
  }

  /// Loads the chapter's translations and pages again, bypassing the cache; stays on the same translation and page.
  Future<void> refreshSources() async {
    final current = state;
    if (current.item == null) return;
    await _openItem(
      ++_token,
      current.itemIndex,
      refresh: true,
      preferredSource: current.source?.description,
      // Without translations nothing was shown yet: the remembered page decides, as on a first open.
      page: current.sources.isEmpty ? null : current.page,
    );
  }

  /// The image of [page] could not be loaded (spec-07: the page offers Retry).
  void reportPageFailure(String page, Object error, StackTrace? stackTrace) {
    final source = state.source;
    _log.warning(
      [
        'Page ${state.pages.indexOf(page) + 1}/${state.pages.length} failed to load: ${_describeChapter()}',
        if (source != null) describeSource(source),
        'url=$page',
      ].join(', '),
      error,
      stackTrace,
    );
  }

  String _describeChapter() {
    final content = describeContent(supplier, id, state.title);
    final item = state.item;
    return item == null ? content : '$content ${describeItem(item, index: state.itemIndex, count: state.items.length)}';
  }

  bool _isCurrent(int token) => ref.mounted && token == _token;

  /// [refresh] reloads translations and pages instead of using the cached ones; [page] overrides the start page and
  /// [preferredSource] the remembered translation.
  Future<void> _openItem(
    int token,
    int index, {
    bool fromEnd = false,
    bool restartCompleted = false,
    bool refresh = false,
    String? preferredSource,
    int? page,
  }) async {
    // Leaving a chapter records where it was left, e.g. the last page of a one-page chapter.
    if (state.ready) await _saveProgress();
    if (!_isCurrent(token)) return;
    state = state.copyWith(
      itemIndex: index,
      sources: const [],
      sourceIndex: 0,
      pages: const [],
      page: 0,
      loading: true,
      clearFailure: true,
    );
    final item = state.items[index];
    final number = item.number;
    final what = _describeChapter();
    _log.info('Loading chapter${refresh ? ' (refresh)' : ''}: $what');
    await _updateItem((item) => item.copyWith(currentItem: number));
    try {
      final all = await (refresh ? item.refreshSources() : item.sources);
      if (!_isCurrent(token)) return;
      final sources = all.whereType<MangaMediaItemSource>().toList();
      if (sources.isEmpty) {
        _log.warning('No translations: $what, got ${describeSourceNames(all)}');
        state = state.copyWith(loading: false, failure: MangaReaderFailure.noPages);
        return;
      }
      _log.info('Translations loaded: $what, ${describeSourceNames(sources)}');
      state = state.copyWith(
        sources: sources,
        sourceIndex: chooseMangaSource(
          sources,
          preferredSource ?? _latest?.currentSourceName,
          languages: {ref.read(appLocaleProvider).languageCode, 'en'},
          isDownloaded: isLocalSource,
        ),
      );
      final remembered = _latest?.positions[number];
      await _loadPages(
        token,
        (count) =>
            page?.clamp(0, count - 1) ??
            mangaStartPage(count, remembered: remembered, fromEnd: fromEnd, restartCompleted: restartCompleted),
        refresh: refresh,
      );
    } catch (e, st) {
      _fail(token, 'Failed to load translations: $what', e, st);
    }
  }

  Future<void> _loadPages(int token, int Function(int count) startPage, {bool refresh = false}) async {
    var what = _describeChapter();
    try {
      final source = state.source!;
      what = '$what, ${describeSource(source)}';
      _log.info('Opening translation: $what');
      final pages = await (refresh ? source.refreshPages() : source.allPages);
      if (!_isCurrent(token)) return;
      _log.info('Loaded ${pages.length} pages: $what');
      if (pages.isEmpty) {
        state = state.copyWith(loading: false, failure: MangaReaderFailure.noPages);
        return;
      }
      state = state.copyWith(
        pages: pages,
        page: startPage(pages.length),
        generation: state.generation + 1,
        loading: false,
      );
    } catch (e, st) {
      _fail(token, 'Failed to load pages: $what', e, st);
    }
  }

  void _fail(int token, String message, Object error, StackTrace stackTrace) {
    _log.warning(message, error, stackTrace);
    if (_isCurrent(token)) state = state.copyWith(loading: false, failure: MangaReaderFailure.loadFailed);
  }

  /// Collection item with the latest synced data (or the untracked one), refreshed with this session's title/image.
  CollectionItem? get _latest {
    final details = _details;
    if (details == null || !ref.mounted) return null;
    final stored = ref.read(collectionItemsProvider).value?[collectionItemKey(supplier, id)];
    return stored?.copyWith(title: details.title, image: details.image) ??
        (_untracked ??= CollectionItem(
          id: id,
          supplier: supplier,
          title: details.title,
          image: details.image,
          mediaType: MediaType.manga,
        ));
  }

  /// Applies [change]; persists only items that are in the collection (saving `status == none` deletes).
  Future<void> _updateItem(CollectionItem Function(CollectionItem item) change) async {
    final latest = _latest;
    if (latest == null) return;
    final updated = change(latest);
    if (updated.status == CollectionStatus.none) {
      _untracked = updated;
    } else {
      await ref.read(collectionItemsProvider.notifier).save(updated);
    }
  }

  /// Reading adds the title to the collection as in progress (as watching does, spec-03 §3.3).
  // SPEC: the page the chapter opens at is not saved; the first page change (or leaving the chapter) is.
  Future<void> _saveProgress() async {
    final latest = _latest;
    final current = state;
    if (latest == null || !current.ready) return;
    final updated = updateMangaProgress(
      latest,
      itemIndex: current.item!.number,
      page: current.page,
      pageCount: current.pages.length,
    );
    if (updated == null) return;
    await ref.read(collectionItemsProvider.notifier).save(updated);
  }
}
