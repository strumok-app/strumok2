import '../../../../../app/widgets/keyboard_shortcuts.dart';
import '../../../../../core/localization.dart';
import '../../../domain/player_session.dart';

/// Key captions shared by the button tooltips and the shortcuts overlay.
abstract final class DesktopKeys {
  static const playPause = 'Space';
  static const previous = '[';
  static const next = ']';
  static const fullscreen = 'F';
  static const playlist = 'P';
  static const sources = 'S';
  static const subtitles = 'C';
  static const mute = 'M';
  static const settings = ',';
  static const help = '?';
}

List<ShortcutEntry> desktopShortcuts(AppLocalizations l10n, PlayerSession session) => [
  (keys: [DesktopKeys.playPause], label: l10n.playerShortcutPlayPause),
  (keys: ['←', '→'], label: l10n.playerShortcutSeek(10)),
  (keys: ['J', 'I'], label: l10n.playerShortcutSeek(60)),
  (keys: ['Shift + ←', 'Shift + →'], label: l10n.playerShortcutFrameStep),
  (keys: ['↑', '↓'], label: l10n.playerShortcutVolume),
  (keys: [DesktopKeys.mute], label: l10n.playerShortcutMute),
  (keys: [DesktopKeys.previous, DesktopKeys.next], label: l10n.playerShortcutPreviousNext),
  (keys: [DesktopKeys.fullscreen, 'Enter'], label: l10n.playerFullscreen),
  (keys: ['Esc'], label: l10n.playerExitFullscreen),
  if (session.items.length > 1) (keys: [DesktopKeys.playlist], label: l10n.detailsEpisodes),
  if (session.sources.isNotEmpty) (keys: [DesktopKeys.sources], label: l10n.playerSource),
  if (session.subtitles.isNotEmpty) (keys: [DesktopKeys.subtitles], label: l10n.playerShortcutSubtitles),
  (keys: [DesktopKeys.settings], label: l10n.playerSettings),
  (keys: [DesktopKeys.help, 'H'], label: l10n.playerShortcutHelp),
];
