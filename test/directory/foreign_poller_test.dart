import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:beacon/core/api.dart';
import 'package:beacon/features/directory/directory.dart';
import 'package:beacon/features/directory/foreign_source.dart';
import 'package:beacon/features/directory/node_chips.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _chip = ValueKey('chip-foreign-poller');
const _local = ValueKey('chip-local-poller');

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

  test('isLocalPoller reads the flag; an older server sends none', () {
    expect(isLocalPoller({'isPoller': true, 'isLocalPoller': true}), isTrue);
    expect(isLocalPoller({'isPoller': true, 'isLocalPoller': false}), isFalse);
    expect(isLocalPoller({'isPoller': true}), isFalse);
    expect(isLocalPoller({'isPoller': true, 'isLocalPoller': null}), isFalse);
    // It shows only while the node polls.
    expect(isLocalPoller({'isPoller': false, 'isLocalPoller': true}), isFalse);
  });

  group('local poller', () {
    final local = {..._node(false), 'isLocalPoller': true};

    testWidgets('the header gets one Local poller chip that explains itself', (
      tester,
    ) async {
      await _pumpDetail(tester, local);
      expect(find.byKey(_local), findsOneWidget);
      expect(find.text('LOCAL POLLER'), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-poller')), findsNothing);
      expect(find.byKey(_chip), findsNothing);
      final chip = tester.widget<NodeChip>(find.byKey(_local));
      expect(chip.color, pollerColor);
      expect(chip.glyph, 'poller');
      expect(chip.dashed, isTrue);
      final tip = tester.widget<Tooltip>(
        find.descendant(of: find.byKey(_local), matching: find.byType(Tooltip)),
      );
      expect(
        tip.message,
        'Runs in local mode: it polls repeaters its owner set up by hand and '
        'follows no server.',
      );
      expect(tip.triggerMode, TooltipTriggerMode.tap);
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await _pumpDetail(
          tester,
          {...local, 'nodeTypeName': 'room_server'},
          width: 320,
          textScale: scale,
        );
        expect(find.byKey(_local), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the list row marks it, glyph only', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpList(tester, [
        {...local, 'id': 'l', 'name': 'Local'},
        {..._node(true), 'id': 'f', 'name': 'Foreign'},
        {..._node(null), 'id': 'old', 'name': 'Old server'},
      ]);
      expect(find.byKey(_local), findsOneWidget);
      expect(find.byKey(_chip), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);
      expect(find.text('LOCAL POLLER'), findsNothing);
      expect(tester.widget<NodeChip>(find.byKey(_local)).label, isNull);
      expect(find.bySemanticsLabel('Local poller'), findsOneWidget);
      handle.dispose();
    });
  });

  group('node detail header', () {
    testWidgets('a foreign poller gets one Foreign poller chip', (
      tester,
    ) async {
      await _pumpDetail(tester, _node(true));
      expect(find.byKey(_chip), findsOneWidget);
      expect(find.text('FOREIGN POLLER'), findsOneWidget);
      // It replaces the Poller chip and the Foreign tag.
      expect(find.byKey(const ValueKey('chip-poller')), findsNothing);
      expect(find.text('FOREIGN'), findsNothing);
      expect(find.text('POLLER'), findsNothing);
      final chip = tester.widget<NodeChip>(find.byKey(_chip));
      expect(chip.color, pollerColor);
      expect(chip.glyph, 'poller');
      expect(chip.dashed, isTrue);
      // The border caution stays its own chip.
      expect(
        find.byKey(const ValueKey('chip-caution-Possibly foreign')),
        findsOneWidget,
      );

      await _pumpDetail(tester, _node(false));
      expect(find.byKey(_chip), findsNothing);
      expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);
      expect(
        tester
            .widget<NodeChip>(find.byKey(const ValueKey('chip-poller')))
            .dashed,
        isFalse,
      );

      await _pumpDetail(tester, _node(null));
      expect(find.byKey(_chip), findsNothing);
      expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);
    });

    testWidgets('the chip explains itself on tap', (tester) async {
      await _pumpDetail(tester, _node(true));
      final tip = tester.widget<Tooltip>(
        find.descendant(of: find.byKey(_chip), matching: find.byType(Tooltip)),
      );
      expect(tip.message, contains("doesn't manage"));
      expect(tip.triggerMode, TooltipTriggerMode.tap);
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await _pumpDetail(
          tester,
          _node(true, type: 'room_server'),
          width: 320,
          textScale: scale,
        );
        expect(find.byKey(_chip), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('node list row', () {
    testWidgets('marks only foreign pollers, glyph only', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpList(tester, [
        {..._node(true), 'id': 'f', 'name': 'Foreign'},
        {..._node(false), 'id': 'o', 'name': 'Own'},
        {..._node(null), 'id': 'old', 'name': 'Old server'},
      ]);
      expect(find.byKey(const ValueKey('chip-poller')), findsNWidgets(2));
      expect(find.byKey(_chip), findsOneWidget);
      expect(find.text('FOREIGN'), findsNothing);
      expect(find.text('FOREIGN POLLER'), findsNothing);
      final chip = tester.widget<NodeChip>(find.byKey(_chip));
      expect(chip.label, isNull);
      expect(chip.dashed, isTrue);
      expect(find.bySemanticsLabel('Foreign poller'), findsOneWidget);
      final row = find.ancestor(
        of: find.text('Foreign'),
        matching: find.byType(Row),
      );
      expect(
        find.descendant(of: row.first, matching: find.byKey(_chip)),
        findsOneWidget,
      );
      handle.dispose();
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await _pumpList(tester, [
          _node(true, type: 'room_server'),
          {..._node(false, type: 'room_server'), 'id': 'o'},
        ], textScale: scale);
        expect(find.byKey(_chip), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a live update without the key keeps the chip', (tester) async {
      final send = await _pumpList(tester, [_node(true)]);
      send({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'node-1', 'isPoller': true, 'name': 'Renamed'},
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('Renamed'), findsOneWidget);
      expect(find.byKey(_chip), findsOneWidget);

      // It shows only while the node polls.
      send({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'node-1', 'isPoller': false},
      });
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_chip), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
