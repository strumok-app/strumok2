import 'package:flutter_test/flutter_test.dart';
import 'package:strumok/core/logging/media_log.dart';

import '../../helpers/fake_player.dart';

void main() {
  test('source names are cut after the first five', () {
    final sources = [for (var i = 1; i <= 7; i++) FakeVideoSource('$i')];

    expect(describeSourceNames(sources), '["1", "2", "3", "4", "5", … +2 more]');
    expect(describeSourceNames(sources.take(5)), '["1", "2", "3", "4", "5"]');
  });
}
