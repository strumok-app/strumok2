import 'dart:math';

import '../../../core/utils/random_pick.dart';

/// Item indexes played in this session and the position in them, walked by shuffle mode (spec-06 §6.5).
final class PlayHistory {
  final List<int> entries;
  final int cursor;

  const PlayHistory([this.entries = const [], this.cursor = -1]);

  bool get canGoBack => cursor > 0;

  int get current => entries[cursor];

  PlayHistory back() => canGoBack ? PlayHistory(entries, cursor - 1) : this;

  /// Records [index] as played right after the current entry, keeping what follows.
  PlayHistory visit(int index) {
    if (cursor >= 0 && current == index) return this;
    if (cursor + 1 < entries.length && entries[cursor + 1] == index) return PlayHistory(entries, cursor + 1);
    return PlayHistory([...entries]..insert(cursor + 1, index), cursor + 1);
  }

  /// Steps forward; at the end picks a random item of [count] not played yet. Once all were played, the history
  /// starts over from the current item.
  PlayHistory advance(int count, Random random) {
    if (cursor + 1 < entries.length) return PlayHistory(entries, cursor + 1);
    final indexes = List.generate(count, (i) => i);
    var played = entries;
    var pick = pickRandomIndex(indexes, random, exclude: played.toSet());
    if (pick == null) {
      played = [current];
      pick = pickRandomIndex(indexes, random, exclude: played.toSet());
    }
    return pick == null ? this : PlayHistory([...played, pick], played.length);
  }
}
