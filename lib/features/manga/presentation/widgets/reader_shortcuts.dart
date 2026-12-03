import '../../../../app/widgets/keyboard_shortcuts.dart';
import '../../../../core/localization.dart';
import '../../domain/manga_reader_state.dart';

/// Desktop key captions shared by the reader's button tooltips and its shortcuts overlay; same letters as the player.
abstract final class ReaderKeys {
  static const previousChapter = '[';
  static const nextChapter = ']';
  static const fullscreen = 'F';
  static const chapters = 'P';
  static const translation = 'S';
  static const settings = ',';
  static const help = '?';
}

/// Arrow captions follow the reading direction: right-to-left, → is the previous page.
List<ShortcutEntry> readerShortcuts(AppLocalizations l10n, MangaReaderState state, {required bool rightToLeft}) => [
  (keys: rightToLeft ? ['→', '←'] : ['←', '→'], label: l10n.readerShortcutPages),
  (keys: ['PgUp', 'PgDn'], label: l10n.readerShortcutPages),
  (keys: ['Shift + Space', 'Space'], label: l10n.readerShortcutPages),
  (keys: ['↑', '↓'], label: l10n.readerShortcutScroll),
  (keys: [ReaderKeys.previousChapter, ReaderKeys.nextChapter], label: l10n.readerShortcutChapters),
  (keys: ['Enter'], label: l10n.readerShortcutControls),
  if (state.items.length > 1) (keys: [ReaderKeys.chapters], label: l10n.detailsChapters),
  if (state.sources.isNotEmpty) (keys: [ReaderKeys.translation], label: l10n.readerTranslation),
  (keys: [ReaderKeys.settings], label: l10n.readerSettings),
  (keys: [ReaderKeys.fullscreen], label: l10n.playerFullscreen),
  (keys: ['Esc'], label: l10n.readerShortcutEscape),
  (keys: [ReaderKeys.help, 'H'], label: l10n.playerShortcutHelp),
];
