import 'dart:convert';
import 'dart:io';

import 'package:beacon/core/api.dart';
import 'package:beacon/core/strings.dart';
import 'package:beacon/core/theme.dart';
import 'package:beacon/core/units.dart';
import 'package:beacon/features/analytics/charts.dart';
import 'package:beacon/features/analytics/transforms.dart';
import 'package:beacon/features/directory/directory.dart';
import 'package:beacon/features/directory/node_chips.dart';
import 'package:beacon/features/directory/node_telemetry.dart';
import 'package:beacon/features/directory/poll_access.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'folds.dart';

const hour = 3600000;

Map<String, dynamic> point(int t, [Map<String, dynamic> more = const {}]) => {
  't': t,
  'readings': 1,
  ...more,
};

void main() {
  group('transforms', () {
    test('battery millivolts become volts', () {
      final s = telemetrySeries(
        [
          point(0, {'batteryMv': 4226}),
        ],
        'batteryMv',
        hour,
        scale: .001,
      );
      expect(s.single.y, closeTo(4.226, 1e-9));
    });

    test('temperature converts through convert', () {
      final s = telemetrySeries(
        [
          point(0, {'temperatureC': 35}),
        ],
        'temperatureC',
        hour,
        convert: (c) => toDisplayTemp(c, 'f'),
      );
      expect(s.single.y, closeTo(95, 1e-9));
    });

    test('readingsLine shows the temperature in the unit', () {
      final points = [
        point(0, {'batteryMv': 4230, 'temperatureC': 16.5}),
      ];
      expect(readingsLine(points, 'c'), '4.23 V · 16.5 °C');
      expect(readingsLine(points, 'f'), '4.23 V · 61.7 °F');
    });

    test('airtime seconds become percent of the counter span', () {
      // 36 s over a 6 h span is 36 / 21600 = 0.1667 %, whatever the bucket.
      final s = airtimeSeries(
        [
          point(0, {'airtimeTxSecs': 36, 'counterSpanSecs': 21600}),
        ],
        'airtimeTxSecs',
        hour,
      );
      expect(s.single.y, closeTo(36 * 100 / 21600, 1e-9));
    });

    test('airtime without a span, or with a zero span, is null', () {
      final s = airtimeSeries(
        [
          point(0, {'airtimeTxSecs': 36}),
          point(hour, {'airtimeTxSecs': 36, 'counterSpanSecs': 0}),
        ],
        'airtimeTxSecs',
        hour,
      );
      expect(s.map((p) => p.y), [null, null]);
    });

    test('airtime above 100 percent is null', () {
      final s = airtimeSeries(
        [
          point(0, {'airtimeTxSecs': 30000, 'counterSpanSecs': 21600}),
          point(hour, {'airtimeTxSecs': 21600, 'counterSpanSecs': 21600}),
        ],
        'airtimeTxSecs',
        hour,
      );
      expect(s.map((p) => p.y), [null, 100]);
    });

    test('airtime keeps the gap break', () {
      final s = airtimeSeries(
        [
          point(0, {'airtimeTxSecs': 1, 'counterSpanSecs': 100}),
          point(3 * hour, {'airtimeTxSecs': 1, 'counterSpanSecs': 100}),
        ],
        'airtimeTxSecs',
        hour,
      );
      expect(s.map((p) => p.x), [0, hour, 3 * hour]);
      expect(s.map((p) => p.y), [1, null, 1]);
    });

    test('missing buckets and missing fields are null, not bridged', () {
      final s = telemetrySeries(
        [
          point(0, {'temperatureC': 10}),
          point(3 * hour, {'temperatureC': 12}),
          point(4 * hour),
        ],
        'temperatureC',
        hour,
      );
      expect(s.map((p) => p.x), [0, hour, 3 * hour, 4 * hour]);
      expect(s.map((p) => p.y), [10, null, 12, null]);
    });

    test('no points gives no series', () {
      expect(telemetrySeries([], 'batteryMv', hour), isEmpty);
    });
  });

  group('sensors', () {
    Map<String, dynamic> sensed(int t, List<Map<String, dynamic>> sensors) =>
        point(t, {'sensors': sensors});

    test('points without sensors have no channels and no chart data', () {
      final points = [
        point(0),
        point(hour, {'sensors': null}),
      ];
      expect(sensorChannels(points, 'humidityPct'), isEmpty);
      expect(sensorSeries(points, 'humidityPct', hour), isEmpty);
      expect(hasChartData(points), false);
    });

    test('a node with only sensor data has chart data', () {
      for (final key in ['temperatureC', 'humidityPct', 'luminosityLux']) {
        expect(
          hasChartData([
            sensed(0, [
              {'channel': 2, key: 1.5},
            ]),
          ]),
          true,
          reason: key,
        );
      }
      // A channel with nothing a chart draws is not data.
      expect(
        hasChartData([
          sensed(0, [
            {'channel': 2, 'iaqAccuracy': 3},
          ]),
        ]),
        false,
      );
    });

    test('one series per channel, lowest first, each with its own gaps', () {
      final series = sensorSeries(
        [
          sensed(0, [
            {'channel': 3, 'humidityPct': 60},
            {'channel': 2, 'humidityPct': 45.5},
          ]),
          sensed(hour, [
            {'channel': 3, 'humidityPct': 61},
          ]),
          // Three hours on: the line breaks after the second point.
          sensed(4 * hour, [
            {'channel': 2, 'humidityPct': 47},
          ]),
        ],
        'humidityPct',
        hour,
      );
      expect(series.keys, ['Channel 2', 'Channel 3']);
      expect(series['Channel 2']!.map((p) => p.y), [45.5, null, null, 47]);
      expect(series['Channel 3']!.map((p) => p.y), [60, 61, null, null]);
      expect(series['Channel 2']!.map((p) => p.x), [
        0,
        hour,
        2 * hour,
        4 * hour,
      ]);
    });

    test('an accuracy reads as calibrating until it reaches 3', () {
      expect(iaqStatus(0), 'Calibrating (0/3)');
      expect(iaqStatus(1), 'Calibrating (1/3)');
      expect(iaqStatus(2), 'Calibrating (2/3)');
      expect(iaqStatus(3), 'Calibrated (3/3)');
      for (final odd in [null, 4, -1, 2.5, 3.0, '3', true]) {
        expect(iaqStatus(odd), isNull, reason: '$odd');
      }
    });

    test('the newest index on a channel gives its accuracy', () {
      final points = [
        sensed(2 * hour, [
          {'channel': 2, 'iaq': 60, 'iaqAccuracy': 1},
          {'channel': 3, 'iaq': 70, 'iaqAccuracy': 9},
        ]),
        sensed(0, [
          {'channel': 2, 'iaq': 50, 'iaqAccuracy': 3},
          {'channel': 3, 'iaq': 70, 'iaqAccuracy': 3},
        ]),
        // No index here, so this accuracy says nothing.
        sensed(3 * hour, [
          {'channel': 2, 'iaqAccuracy': 2},
        ]),
      ];
      expect(newestIaqAccuracy(points, 2), 1);
      expect(newestIaqAccuracy(points, 3), isNull);
      expect(newestIaqAccuracy(points, 4), isNull);
    });

    test('a lone air quality channel gives the chart its accuracy', () {
      final points = [
        sensed(0, [
          {'channel': 2, 'iaq': 50, 'iaqAccuracy': 3},
        ]),
        sensed(hour, [
          {'channel': 2, 'iaq': 55, 'iaqAccuracy': 1},
        ]),
      ];
      expect(airQualityAccuracy(points), 1);
      expect(airQualitySeries(points, hour).keys, ['Channel 2']);
      expect(airQualitySeries(points, hour)['Channel 2']!.map((p) => p.y), [
        50,
        55,
      ]);
      expect(
        airQualityAccuracy([
          sensed(0, [
            {'channel': 2, 'iaq': 50},
          ]),
        ]),
        isNull,
      );
    });

    test('several air quality channels each say theirs in the legend', () {
      final points = [
        sensed(0, [
          {'channel': 2, 'iaq': 50, 'iaqAccuracy': 3},
          {'channel': 3, 'iaq': 80, 'iaqAccuracy': 0},
          {'channel': 4, 'iaq': 90},
        ]),
      ];
      expect(airQualityAccuracy(points), isNull);
      expect(airQualitySeries(points, hour).keys, [
        'Channel 2 · Calibrated (3/3)',
        'Channel 3 · Calibrating (0/3)',
        'Channel 4',
      ]);
    });

    test('gas is kilohms, a line for every channel that sent a resistance', () {
      final points = [
        sensed(0, [
          {'channel': 2, 'gasOhms': 50000},
          {'channel': 3, 'gasOhms': 61000, 'iaq': 50, 'iaqAccuracy': 3},
        ]),
      ];
      expect(sensorChannels(points, 'gasOhms'), [2, 3]);
      expect(sensorChannels(points, 'iaq'), [3]);
      final gas = sensorMetrics.firstWhere((m) => m.key == 'gasOhms');
      final series = sensorSeries(points, gas.key, hour, scale: gas.scale);
      expect(series.keys, ['Channel 2', 'Channel 3']);
      expect(series['Channel 2']!.single.y, closeTo(50, 1e-9));
      expect(series['Channel 3']!.single.y, closeTo(61, 1e-9));
    });

    test('an accuracy written as a whole decimal still counts', () {
      final points = [
        sensed(0, [
          {'channel': 2, 'iaq': 50, 'iaqAccuracy': 2.0},
        ]),
      ];
      expect(newestIaqAccuracy(points, 2), 2);
    });

    test('a sensor without a channel is skipped', () {
      expect(
        sensorChannels([
          sensed(0, [
            {'humidityPct': 45.5},
          ]),
        ], 'humidityPct'),
        isEmpty,
      );
    });
  });

  group('section', () {
    Future<List<Uri>> pump(
      WidgetTester tester, {
      String type = 'repeater',
      bool polling = true,
      int telemetryStatus = 200,
      int Function(Uri)? statusFor,
      Map<String, dynamic>? telemetry,
      Map<String, dynamic>? pollingBody,
      void Function(String, String)? onOpen,
      String temperatureUnit = 'c',
      String? observerId,
      double width = 800,
    }) async {
      tester.view.physicalSize = Size(width, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final seen = <Uri>[];
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        transientRetries: 0,
        client: MockClient((request) async {
          seen.add(request.url);
          final path = request.url.path;
          if (path.endsWith('/info')) {
            return http.Response(
              jsonEncode({
                'features': {'polling': polling},
                'display': {'temperatureUnit': temperatureUnit},
              }),
              200,
            );
          }
          if (path.endsWith('/telemetry')) {
            return http.Response(
              jsonEncode(
                telemetry ??
                    {
                      'range': '168h',
                      'interval': '6h',
                      'polled': false,
                      'points': [],
                    },
              ),
              statusFor?.call(request.url) ?? telemetryStatus,
            );
          }
          if (path.endsWith('/polling')) {
            return http.Response(
              jsonEncode(
                pollingBody ??
                    {'polled': false, 'poller': null, 'standbys': []},
              ),
              200,
            );
          }
          final body = path.endsWith('/observations')
              ? {'items': [], 'hasMore': false}
              : path.endsWith('/neighbors')
              ? []
              : {
                  'id': 'node-1',
                  'publicKey': 'pk',
                  'nodeTypeName': type,
                  'observerId': ?observerId,
                };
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
            onOpen: onOpen ?? (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openFolds(tester);
      return seen;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic> data() => {
      'range': '168h',
      'interval': '6h',
      'polled': true,
      'points': [
        point(now - 12 * hour, {
          'batteryMv': 4100,
          'temperatureC': 16.5,
          'noiseFloorDb': -97,
          'airtimeTxSecs': 1.5,
          'airtimeRxSecs': 220,
          'counterSpanSecs': 21600,
        }),
        point(now - 6 * hour, {'batteryMv': 4000}),
      ],
    };
    final poller = {
      'polled': true,
      'latestReadingAt': now - hour,
      'poller': {'observerId': 'obs-9', 'name': 'HOWL V4.2'},
      'standbys': [
        {'observerId': 'obs-3', 'name': 'Two', 'rank': 1},
        {'observerId': 'obs-4', 'name': 'Three', 'rank': 2},
      ],
    };

    testWidgets('no section for a companion', (tester) async {
      final seen = await pump(tester, type: 'companion', telemetry: data());
      expect(find.text('TELEMETRY'), findsNothing);
      expect(seen.where((u) => u.path.contains('telemetry')), isEmpty);
    });

    testWidgets('no section for a node that is an observer', (tester) async {
      final seen = await pump(
        tester,
        observerId: 'obs-1',
        telemetry: data(),
        pollingBody: poller,
      );
      expect(seen.where((u) => u.path.contains('telemetry')), isEmpty);
      expect(seen.where((u) => u.path.contains('polling')), isEmpty);
      expect(find.text('Request telemetry'), findsNothing);
      expect(find.text('TELEMETRY'), findsNothing);
    });

    testWidgets('no section when polling is off', (tester) async {
      final seen = await pump(tester, polling: false, telemetry: data());
      expect(find.text('TELEMETRY'), findsNothing);
      expect(seen.where((u) => u.path.contains('telemetry')), isEmpty);
    });

    testWidgets('no section when the route answers 404', (tester) async {
      await pump(tester, telemetryStatus: 404, pollingBody: poller);
      expect(find.text('TELEMETRY'), findsNothing);
    });

    testWidgets('nothing when there is no telemetry and no poller', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('TELEMETRY'), findsNothing);
    });

    testWidgets('a failed first load renders nothing', (tester) async {
      await pump(tester, telemetryStatus: 500, pollingBody: poller);
      expect(find.text('TELEMETRY'), findsNothing);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.text(trKey('nodeTelemetry.failed')), findsNothing);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('a failed later load keeps the section, dropdown and retry', (
      tester,
    ) async {
      var fail = false;
      await pump(
        tester,
        telemetry: data(),
        pollingBody: poller,
        statusFor: (_) => fail ? 500 : 200,
      );
      expect(find.text('BATTERY (V)'), findsOneWidget);
      fail = true;
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(trKey('nodeTelemetry.range24h')).last);
      await tester.pumpAndSettle();
      expect(find.text('TELEMETRY'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
      expect(find.text(trKey('nodeTelemetry.failed')), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('every chart in the section draws dots', (tester) async {
      await pump(tester, telemetry: data(), pollingBody: poller);
      final charts = tester.widgetList<TimeChart>(find.byType(TimeChart));
      expect(charts.length, 4);
      expect(charts.every((c) => c.showDots), isTrue);
    });

    testWidgets('24h charts dash short gaps only between adjacent readings', (
      tester,
    ) async {
      await pump(
        tester,
        telemetry: {
          'polled': true,
          'points': [
            point(0, {'temperatureC': 0}),
            point(3 * hour, {'temperatureC': 6}),
            point(5 * hour, {'temperatureC': 8}),
            point(6 * hour, {'temperatureC': 9}),
            point(7 * hour),
            point(8 * hour, {'temperatureC': 12}),
            point(12 * hour, {'temperatureC': 13}),
          ],
        },
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(trKey('nodeTelemetry.range24h')).last);
      await tester.pumpAndSettle();

      final bars = tester
          .widget<LineChart>(find.byType(LineChart))
          .data
          .lineBarsData;
      final readings = bars.singleWhere((bar) => bar.dashArray == null);
      expect(
        [for (final s in readings.spots) s.isNull() ? null : s.y],
        [0, null, 6, null, 8, 9, null, 12, null, 13],
      );
      final bridge = bars.singleWhere((bar) => bar.dashArray != null);
      expect(bridge.dotData.show, isFalse);
      expect(
        [for (final s in bridge.spots.where((s) => s.isNotNull())) (s.x, s.y)],
        [(0, 0), (3 * hour, 6), (3 * hour, 6), (5 * hour, 8)],
      );
    });

    testWidgets('a failure after a range change recovers on retry', (
      tester,
    ) async {
      var fail = false;
      final seen = await pump(
        tester,
        telemetry: data(),
        pollingBody: poller,
        statusFor: (_) => fail ? 500 : 200,
      );
      fail = true;
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(trKey('nodeTelemetry.range24h')).last);
      await tester.pumpAndSettle();
      expect(find.text('TELEMETRY'), findsOneWidget);
      expect(find.text(trKey('nodeTelemetry.failed')), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text(trKey('nodeTelemetry.failed')), findsNothing);
      expect(find.text('BATTERY (V)'), findsOneWidget);
      final last = seen.lastWhere((u) => u.path.endsWith('/telemetry'));
      expect(last.queryParameters['range'], '24h');
    });

    testWidgets('a polled node with no points in range says so', (
      tester,
    ) async {
      await pump(
        tester,
        telemetry: {'polled': true, 'points': []},
        pollingBody: poller,
      );
      expect(find.text('No readings in this range'), findsOneWidget);
      expect(find.text(trKey('nodeTelemetry.waiting')), findsNothing);
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    });

    testWidgets('one waiting line with a poller and no points', (tester) async {
      await pump(tester, pollingBody: poller);
      expect(find.text('TELEMETRY'), findsOneWidget);
      expect(find.text(trKey('nodeTelemetry.waiting')), findsOneWidget);
      expect(find.text('BATTERY (V)'), findsNothing);
    });

    testWidgets('charts with data, poller, last reading and standbys', (
      tester,
    ) async {
      String? opened;
      final seen = await pump(
        tester,
        telemetry: data(),
        pollingBody: poller,
        onOpen: (kind, id) => opened = '$kind:$id',
      );
      final request = seen.firstWhere((u) => u.path.endsWith('/telemetry'));
      expect(request.queryParameters, {'range': '168h', 'interval': '6h'});
      expect(find.text('TELEMETRY'), findsOneWidget);
      expect(find.text('BATTERY (V)'), findsOneWidget);
      expect(find.text('TEMPERATURE (°C)'), findsOneWidget);
      expect(find.text('NOISE FLOOR (DBM)'), findsOneWidget);
      expect(find.text('AIRTIME TX AND RX (% OF TIME)'), findsOneWidget);
      final line = find.descendant(
        of: find.byKey(const ValueKey('poll-line')),
        matching: find.byType(Text),
      );
      expect(
        tester.widget<Text>(line).data,
        matches(RegExp(r'^Polled · .+ · by HOWL V4\.2 · 2 standby observers$')),
      );
      expect(find.text(trKey('nodeTelemetry.waiting')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('poll-line')));
      expect(opened, 'observer:obs-9');
    });

    const pollKey =
        'ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34';
    Map<String, dynamic> polledAs(Map<String, dynamic> more) => {
      ...poller,
      'poller': {'observerId': 'obs-9', 'name': 'HOWL V4.2', ...more},
    };

    /// Records what the section copies.
    List<String> clipboard(WidgetTester tester) {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      return copied;
    }

    testWidgets('no access chip or note when the poller says no access', (
      tester,
    ) async {
      await pump(tester, telemetry: data(), pollingBody: poller);
      expect(find.byKey(const ValueKey('chip-access-full')), findsNothing);
      expect(find.byKey(const ValueKey('chip-access-base')), findsNothing);
      expect(find.byType(GrantHint), findsNothing);
    });

    for (final access in ['read_only', 'read_write']) {
      testWidgets('a $access poller shows Full telemetry and no note', (
        tester,
      ) async {
        await pump(
          tester,
          telemetry: data(),
          pollingBody: polledAs({
            'access': access,
            'pollKey': pollKey,
            'pollKeyVerified': true,
          }),
        );
        final chip = tester.widget<NodeChip>(
          find.byKey(const ValueKey('chip-access-full')),
        );
        expect(chip.label, 'FULL TELEMETRY');
        expect(find.byKey(const ValueKey('chip-access-base')), findsNothing);
        expect(find.byType(GrantHint), findsNothing);
      });
    }

    testWidgets('a guest poller shows Base telemetry and the grant command', (
      tester,
    ) async {
      final copied = clipboard(tester);
      await pump(
        tester,
        width: 375,
        telemetry: data(),
        pollingBody: polledAs({
          'access': 'guest',
          'pollKey': pollKey,
          'pollKeyVerified': true,
          'keyMode': 'own',
        }),
      );
      expect(tester.takeException(), isNull);
      final chip = tester.widget<NodeChip>(
        find.byKey(const ValueKey('chip-access-base')),
      );
      expect(chip.label, 'BASE TELEMETRY');
      expect(find.byKey(const ValueKey('grant-hint')), findsOneWidget);
      expect(
        find.textContaining('HOWL V4.2 polls this repeater as a guest'),
        findsOneWidget,
      );
      expect(find.text('setperm $pollKey 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('grant-copy')));
      await tester.pump();
      expect(copied, ['setperm $pollKey 1']);

      // The explanation stays folded until asked for.
      expect(find.byKey(const ValueKey('grant-copy-undo')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('grant-what')));
      await tester.pump();
      for (final label in [
        'Run by:',
        'Gives:',
        'It can then read:',
        'It cannot:',
        'Location:',
        'Lasts:',
      ]) {
        expect(find.textContaining(label, findRichText: true), findsOneWidget);
      }
      await tester.ensureVisible(find.byKey(const ValueKey('grant-copy-undo')));
      await tester.tap(find.byKey(const ValueKey('grant-copy-undo')));
      await tester.pump();
      expect(copied.last, 'setperm $pollKey 0');
    });

    for (final (name, more) in [
      ('an unverified key', {'pollKey': pollKey}),
      (
        'a key marked unverified',
        {'pollKey': pollKey, 'pollKeyVerified': false},
      ),
      ('no key', {'pollKeyVerified': true}),
      ('a malformed key', {'pollKey': 'nope', 'pollKeyVerified': true}),
    ]) {
      testWidgets('a guest poller with $name gets no command', (tester) async {
        await pump(
          tester,
          telemetry: data(),
          pollingBody: polledAs({'access': 'guest', ...more}),
        );
        expect(find.byKey(const ValueKey('chip-access-base')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('grant-hint-unverified')),
          findsOneWidget,
        );
        expect(
          find.textContaining('has not proven its polling key yet'),
          findsOneWidget,
        );
        expect(find.textContaining('setperm'), findsNothing);
        expect(find.byKey(const ValueKey('grant-copy')), findsNothing);
      });
    }

    testWidgets('a standby as guest draws nothing', (tester) async {
      await pump(
        tester,
        telemetry: data(),
        pollingBody: {
          ...poller,
          'standbys': [
            {
              'observerId': 'obs-3',
              'name': 'Two',
              'rank': 1,
              'access': 'guest',
              'pollKey': pollKey,
              'pollKeyVerified': true,
            },
          ],
        },
      );
      expect(find.byKey(const ValueKey('chip-access-base')), findsNothing);
      expect(find.byType(GrantHint), findsNothing);
    });

    testWidgets('the grant note is translated', (tester) async {
      language = 'fr';
      addTearDown(() => language = 'en');
      await pump(
        tester,
        telemetry: data(),
        pollingBody: polledAs({
          'access': 'guest',
          'pollKey': pollKey,
          'pollKeyVerified': true,
        }),
      );
      expect(find.text('TÉLÉMÉTRIE DE BASE'), findsOneWidget);
      expect(
        find.textContaining('HOWL V4.2 interroge ce répéteur'),
        findsOneWidget,
      );
    });

    testWidgets('the temperature chart follows the instance unit', (
      tester,
    ) async {
      await pump(tester, telemetry: data(), temperatureUnit: 'f');
      expect(find.text('TEMPERATURE (°F)'), findsOneWidget);
      expect(find.text('TEMPERATURE (°C)'), findsNothing);
    });

    testWidgets('only charts that carry data are drawn', (tester) async {
      await pump(
        tester,
        telemetry: {
          'polled': true,
          'points': [
            point(now - hour, {'batteryMv': 4000}),
          ],
        },
      );
      expect(find.text('BATTERY (V)'), findsOneWidget);
      expect(find.text('TEMPERATURE (°C)'), findsNothing);
      expect(find.text('AIRTIME TX AND RX (% OF TIME)'), findsNothing);
    });

    Map<String, List<ChartPoint>> seriesOf(WidgetTester tester, String title) =>
        tester
            .widget<TimeChart>(
              find.descendant(
                of: find.ancestor(
                  of: find.text(title),
                  matching: find.byType(AnalyticsCard),
                ),
                matching: find.byType(TimeChart),
              ),
            )
            .series;
    const sensorTitles = [
      'HUMIDITY',
      'PRESSURE',
      'GAS',
      'AIR QUALITY',
      'SENSOR VOLTAGE',
      'CURRENT',
      'POWER',
      'DISTANCE',
      'MOISTURE',
      'LIGHT',
    ];

    testWidgets('no sensor chart without sensors', (tester) async {
      await pump(tester, telemetry: data());
      for (final title in sensorTitles) {
        expect(find.text(title), findsNothing, reason: title);
      }
      expect(seriesOf(tester, 'TEMPERATURE (°C)').keys, ['Temperature']);
    });

    testWidgets('a chart per sensor measurement, a line per channel', (
      tester,
    ) async {
      await pump(
        tester,
        telemetry: {
          'polled': true,
          'points': [
            point(now - 2 * hour, {
              'batteryMv': 3940,
              'sensors': [
                {
                  'channel': 2,
                  'temperatureC': 21.4,
                  'humidityPct': 45.5,
                  'pressureHpa': 1013.2,
                  'iaq': 50,
                  'iaqAccuracy': 3,
                },
                {
                  'channel': 3,
                  'voltageV': 8.7,
                  'currentA': 0.122,
                  'powerW': 1.061,
                  'humidityPct': 60,
                },
              ],
            }),
          ],
        },
      );
      expect(seriesOf(tester, 'HUMIDITY').keys, ['Channel 2', 'Channel 3']);
      expect(seriesOf(tester, 'PRESSURE').keys, ['Channel 2']);
      expect(seriesOf(tester, 'AIR QUALITY').keys, ['Channel 2']);
      expect(seriesOf(tester, 'SENSOR VOLTAGE').keys, ['Channel 3']);
      expect(seriesOf(tester, 'CURRENT').keys, ['Channel 3']);
      expect(seriesOf(tester, 'POWER')['Channel 3']!.single.y, 1.061);
      for (final title in ['GAS', 'DISTANCE', 'MOISTURE', 'LIGHT']) {
        expect(find.text(title), findsNothing, reason: title);
      }
      // The repeater sent no temperature of its own; the sensor's still shows.
      expect(seriesOf(tester, 'TEMPERATURE (°C)').keys, ['Channel 2']);
    });

    testWidgets('two air quality channels keep the title and label the lines', (
      tester,
    ) async {
      await pump(
        tester,
        telemetry: {
          'polled': true,
          'points': [
            point(now - hour, {
              'sensors': [
                {'channel': 2, 'iaq': 50, 'iaqAccuracy': 3},
                {'channel': 3, 'iaq': 80, 'iaqAccuracy': 1},
              ],
            }),
          ],
        },
      );
      expect(seriesOf(tester, 'AIR QUALITY').keys, [
        'Channel 2 · Calibrated (3/3)',
        'Channel 3 · Calibrating (1/3)',
      ]);
      expect(find.byKey(const ValueKey('chip-iaq')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    Map<String, dynamic> airQuality(Map<String, dynamic> sensor) => {
      'polled': true,
      'points': [
        point(now - hour, {
          'sensors': [
            {'channel': 2, 'iaq': 50, ...sensor},
          ],
        }),
      ],
    };
    final iaqCard = find.ancestor(
      of: find.text('AIR QUALITY'),
      matching: find.byType(AnalyticsCard),
    );
    final iaqChipIn = find.descendant(
      of: iaqCard,
      matching: find.byKey(const ValueKey('chip-iaq')),
    );

    testWidgets('one air quality channel puts its chip in the card header', (
      tester,
    ) async {
      await pump(tester, telemetry: airQuality({'iaqAccuracy': 1}));
      final colors = BeaconColors.of(tester.element(iaqChipIn));
      expect(tester.widget<NodeChip>(iaqChipIn).label, 'CALIBRATING (1/3)');
      expect(tester.widget<NodeChip>(iaqChipIn).color, colors.warning);
      expect(seriesOf(tester, 'AIR QUALITY').keys, ['Channel 2']);
      // The chip ends the title's line.
      expect(
        tester.getCenter(iaqChipIn).dy,
        moreOrLessEquals(
          tester.getCenter(find.text('AIR QUALITY')).dy,
          epsilon: 2,
        ),
      );
      expect(
        tester.getRect(iaqChipIn).left,
        greaterThan(tester.getRect(find.text('AIR QUALITY')).right),
      );
      await tester.tap(iaqChipIn);
      await tester.pumpAndSettle();
      expect(find.text(trKey('sensors.accuracyHelp')), findsOneWidget);
    });

    testWidgets('a calibrated channel gets a green chip, an unknown one none', (
      tester,
    ) async {
      await pump(tester, telemetry: airQuality({'iaqAccuracy': 3}));
      final colors = BeaconColors.of(tester.element(iaqChipIn));
      expect(tester.widget<NodeChip>(iaqChipIn).label, 'CALIBRATED (3/3)');
      expect(tester.widget<NodeChip>(iaqChipIn).color, colors.success);
      await pump(tester, telemetry: airQuality({}));
      expect(iaqCard, findsOneWidget);
      expect(iaqChipIn, findsNothing);
    });

    for (final code in supportedLanguages) {
      for (final width in [320.0, 375.0]) {
        testWidgets('the header chip fits the card at $width in $code', (
          tester,
        ) async {
          addTearDown(() => language = 'en');
          await tester.runAsync(() async {
            final bytes = File('assets/fonts/JetBrainsMono.ttf')
                .readAsBytesSync();
            await (FontLoader(
              'JetBrainsMono',
            )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
          });
          language = code;
          await pump(
            tester,
            telemetry: airQuality({'iaqAccuracy': 2}),
            width: width,
          );
          expect(tester.takeException(), isNull);
          final card = find.ancestor(
            of: find.text(trKey('sensors.airQuality').toUpperCase()),
            matching: find.byType(AnalyticsCard),
          );
          final chip = find.descendant(
            of: card,
            matching: find.byKey(const ValueKey('chip-iaq')),
          );
          expect(
            tester.getRect(chip).left,
            greaterThanOrEqualTo(tester.getRect(card).left),
          );
          expect(
            tester.getRect(chip).right,
            lessThanOrEqualTo(tester.getRect(card).right),
          );
        });
      }
    }

    testWidgets('the less common measurements chart the same way', (
      tester,
    ) async {
      await pump(
        tester,
        telemetry: {
          'polled': true,
          'points': [
            point(now - hour, {
              'sensors': [
                {
                  'channel': 2,
                  'gasOhms': 50000,
                  'distanceM': 1.5,
                  'percent': 33,
                  'luminosityLux': 120,
                },
              ],
            }),
          ],
        },
      );
      expect(seriesOf(tester, 'GAS')['Channel 2']!.single.y, closeTo(50, 1e-9));
      expect(seriesOf(tester, 'DISTANCE').keys, ['Channel 2']);
      expect(seriesOf(tester, 'MOISTURE').keys, ['Channel 2']);
      expect(seriesOf(tester, 'LIGHT').keys, ['Channel 2']);
      expect(find.text('AIR QUALITY'), findsNothing);
    });

    testWidgets('sensor temperature joins the temperature chart in the unit', (
      tester,
    ) async {
      final telemetry = data();
      (telemetry['points'] as List).add(
        point(now - hour, {
          'sensors': [
            {'channel': 2, 'temperatureC': 35},
          ],
        }),
      );
      await pump(tester, telemetry: telemetry, temperatureUnit: 'f');
      final series = seriesOf(tester, 'TEMPERATURE (°F)');
      expect(series.keys, ['Temperature', 'Channel 2']);
      expect(series['Channel 2']!.last.y, closeTo(95, 1e-9));
      expect(find.text('TEMPERATURE (°F)'), findsOneWidget);
    });

    testWidgets('the channel label is translated', (tester) async {
      language = 'fr';
      addTearDown(() => language = 'en');
      expect(channelLabel(2), 'Canal 2');
      language = 'sv';
      expect(channelLabel(3), 'Kanal 3');
    });

    testWidgets('the range dropdown asks for another window', (tester) async {
      final seen = await pump(tester, telemetry: data(), pollingBody: poller);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(trKey('nodeTelemetry.range24h')).last);
      await tester.pumpAndSettle();
      final last = seen.lastWhere((u) => u.path.endsWith('/telemetry'));
      expect(last.queryParameters, {'range': '24h', 'interval': '1h'});
    });
  });
}
