import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:beacon/core/api.dart';
import 'package:beacon/features/directory/directory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _tag = ValueKey('chip-foreign-poller');

void _size(WidgetTester tester, double width, double textScale) {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _pumpDetail(
  WidgetTester tester,
  Map<String, dynamic> node, {
  double width = 375,
  double textScale = 1,
}) async {
  _size(tester, width, textScale);
  final api = ApiClient(
    Uri.parse('https://test.invalid'),
    client: MockClient((r) async {
      final path = r.url.path;
      final body = path.endsWith('/observations')
          ? {'items': [], 'hasMore': false}
          : path.endsWith('/neighbors')
          ? []
          : node;
      return http.Response(jsonEncode(body), 200);
    }),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: EntityDetailScreen(
        kind: 'node',
        id: 'node-1',
        api: api,
        region: const {},
        onOpen: (_, _) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Returns a sender for live events.
Future<void Function(Map<String, dynamic>)> _pumpList(
  WidgetTester tester,
  List<Map<String, dynamic>> items, {
  double width = 320,
  double textScale = 1,
}) async {
  _size(tester, width, textScale);
  final events = StreamController<Map<String, dynamic>>.broadcast();
  addTearDown(events.close);
  final api = ApiClient(
    Uri.parse('https://test.invalid'),
    client: MockClient((r) async {
      if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
      return http.Response(jsonEncode({'items': items, 'hasMore': false}), 200);
    }),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DirectoryScreen(
          kind: 'nodes',
          api: api,
          region: const {},
          events: events.stream,
          onOpen: (_, _) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return events.add;
}

Map<String, dynamic> _node(Object? foreign, {String type = 'repeater'}) => {
  'id': 'node-1',
  'name': 'Hilltop poller with a long name',
  'nodeTypeName': type,
  'isObserver': true,
  'isPoller': true,
  'possiblyForeign': true,
  'lastSeen': DateTime.now().millisecondsSinceEpoch - 3 * 3600 * 1000,
  'isForeignPoller': ?foreign,
};

/// Real widths: the test font draws every glyph a full em wide.
Future<void> _fonts() async {
  for (final (family, file) in [
    ('Inter', 'assets/fonts/Inter.ttf'),
    ('JetBrainsMono', 'assets/fonts/JetBrainsMono.ttf'),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

void main() {
  setUpAll(_fonts);

  group('node detail header', () {
    testWidgets(
      'shows the Foreign tag after Poller only for a foreign poller',
      (tester) async {
        await _pumpDetail(tester, _node(true));
        expect(find.byKey(_tag), findsOneWidget);
        expect(find.text('FOREIGN'), findsOneWidget);
        final poller = tester.getTopLeft(
          find.byKey(const ValueKey('chip-poller')),
        );
        final tag = tester.getTopLeft(find.byKey(_tag));
        expect(tag.dy > poller.dy || tag.dx > poller.dx, isTrue);
        // The border caution stays its own chip.
        expect(
          find.byKey(const ValueKey('chip-caution-Possibly foreign')),
          findsOneWidget,
        );

        await _pumpDetail(tester, _node(false));
        expect(find.byKey(_tag), findsNothing);
        expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);

        await _pumpDetail(tester, _node(null));
        expect(find.byKey(_tag), findsNothing);
        expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);
      },
    );

    testWidgets('the tag explains itself', (tester) async {
      await _pumpDetail(tester, _node(true));
      final tip = tester.widget<Tooltip>(
        find.descendant(of: find.byKey(_tag), matching: find.byType(Tooltip)),
      );
      expect(tip.message, contains("doesn't manage"));
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await _pumpDetail(
          tester,
          _node(true, type: 'room_server'),
          width: 320,
          textScale: scale,
        );
        expect(find.byKey(_tag), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('node list row', () {
    testWidgets('tags only foreign pollers', (tester) async {
      await _pumpList(tester, [
        {..._node(true), 'id': 'f', 'name': 'Foreign'},
        {..._node(false), 'id': 'o', 'name': 'Own'},
        {..._node(null), 'id': 'old', 'name': 'Old server'},
      ]);
      expect(find.byKey(const ValueKey('chip-poller')), findsNWidgets(3));
      expect(find.byKey(_tag), findsOneWidget);
      final row = find.ancestor(
        of: find.text('Foreign'),
        matching: find.byType(Row),
      );
      expect(
        find.descendant(of: row.first, matching: find.byKey(_tag)),
        findsOneWidget,
      );
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await _pumpList(tester, [
          _node(true, type: 'room_server'),
        ], textScale: scale);
        expect(find.byKey(_tag), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a live update without the key keeps the tag', (tester) async {
      final send = await _pumpList(tester, [_node(true)]);
      send({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'node-1', 'isPoller': true, 'name': 'Renamed'},
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('Renamed'), findsOneWidget);
      expect(find.byKey(_tag), findsOneWidget);

      // It shows only while the node polls.
      send({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'node-1', 'isPoller': false},
      });
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_tag), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
