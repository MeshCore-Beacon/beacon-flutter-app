import 'dart:convert';

import 'package:beacon/core/json.dart';
import 'package:beacon/features/map/map_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('frames reuse typed hops without changing their coordinates', () {
    final nodes = <Json>[
      {'id': 'a', 'lat': 43, 'lng': -80},
      {'id': 'b', 'lat': 44, 'lng': -81},
      {'id': 'c', 'lat': 45, 'lng': -82},
    ];
    final flow = <String, dynamic>{'nodes': nodes, 'start': 30};
    final saved = jsonEncode(flow);
    final dynamicFlow = object(jsonDecode(saved));
    expect(flowPathNodes(flow), same(nodes));
    for (final now in [0, 30, 270, 510, 990, 1889, 1990, 1991]) {
      expect(flowFrame([flow], now), flowFrame([dynamicFlow], now));
    }
    expect(jsonEncode(flow), saved);
    expect(flowFrame([flow], 1990), flowFrame([], 1990));
  });

  test(
    'untyped routes still drop malformed hops and tolerate missing lists',
    () {
      expect(flowPathNodes({}), isEmpty);
      expect(
        flowPathNodes({
          'nodes': <dynamic>[
            null,
            {'id': 'a'},
            2,
          ],
        }),
        [
          {'id': 'a'},
        ],
      );
    },
  );
}
