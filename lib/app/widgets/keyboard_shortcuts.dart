import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/localization.dart';

typedef ShortcutEntry = ({List<String> keys, String label});

/// Pressed alone they do not close the [ShortcutsOverlay]: Shift is the first half of `?`.
final shortcutModifierKeys = {
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
};

/// Tooltip text with the keyboard shortcut, e.g. `Next (])`; the plain label when there is no shortcut.
String tooltipWithShortcut(BuildContext context, String label, String? shortcut) =>
    shortcut == null ? label : context.l10n.playerShortcutHint(label, shortcut);

/// Full-area keyboard cheat sheet; a click anywhere dismisses it (keys are handled by the owner).
class ShortcutsOverlay extends StatelessWidget {
  final List<ShortcutEntry> entries;
  final VoidCallback onClose;

  const ShortcutsOverlay({super.key, required this.entries, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    return GestureDetector(
      key: const Key('shortcutsOverlay'),
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      child: ColoredBox(
        color: Colors.black87,
        child: LayoutBuilder(
          builder: (context, constraints) {
            const padding = 24.0;
            const columnSpacing = 24.0;
            const maxContentWidth = 760.0;
            final available = (constraints.maxWidth - padding * 2).clamp(0.0, maxContentWidth);
            // Two columns once there is room for them, so the sheet stays short enough to avoid scrolling.
            final columns = available >= 520 ? 2 : 1;
            final itemWidth = (available - columnSpacing * (columns - 1)) / columns;

            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(padding),
                child: SizedBox(
                  width: available,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.playerShortcutsTitle, style: theme.textTheme.titleLarge?.copyWith(color: Colors.white)),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: columnSpacing,
                        runSpacing: 4,
                        children: [
                          for (final entry in entries)
                            SizedBox(
                              width: itemWidth,
                              child: _ShortcutRow(entry: entry),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        l10n.playerShortcutsClose,
                        style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  final ShortcutEntry entry;

  const _ShortcutRow({required this.entry});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        SizedBox(
          width: 80,
          child: Wrap(spacing: 4, runSpacing: 4, children: [for (final key in entry.keys) _KeyCap(key)]),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(entry.label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white)),
        ),
      ],
    ),
  );
}

class _KeyCap extends StatelessWidget {
  final String caption;

  const _KeyCap(this.caption);

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 28),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.white12,
      border: Border.all(color: Colors.white38),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(caption, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Colors.white)),
  );
}
