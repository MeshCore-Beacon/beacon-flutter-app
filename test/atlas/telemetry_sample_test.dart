import 'dart:convert';

import 'package:beacon/features/atlas/atlas.dart';
import 'package:beacon/features/atlas/atlas_sync.dart';
import 'package:beacon/features/atlas/atlas_widgets.dart';
import 'package:beacon/features/atlas/telemetry_sample.dart';
import 'package:flutter_test/flutter_test.dart';

const nodeId = '11111111-1111-4111-8111-111111111111';
final key = 'ab' * 32;
final now = DateTime.utc(2026, 9, 29, 12).millisecondsSinceEpoch;
// Ten minutes into the hour; hour(n) is the bucket n hours back.
final tick = now + 600000;
int hour(int n) => now - n * hourMs;

/// Real-shaped readings: counters carry their own span, then a reboot (uptime
/// drops) with no counters and no temperature.
Map<String, dynamic> fixture() => {
  'range': '24h',
  'interval': '1h',
  'polled': true,
  'points': [
    {
      't': hour(10),
      'readings': 3,
      'batteryMv': 4100,
      'temperatureC': 15.2,
      'noiseFloorDb': -112,
      'uptimeSeconds': 500000,
      'airtimeTxSecs': 216.0,
      'airtimeRxSecs': 2160.0,
      'packetsReceived': 3600,
      'packetsSent': 360,
      'receiveErrors': 108,
      'counterSpanSecs': 21600,
    },
    {
      't': hour(4),
      'readings': 1,
      'batteryMv': 4226,
      'noiseFloorDb': -97,
      'lastSnrDb': 12.0,
      'lastRssiDb': -20,
      'uptimeSeconds': 1800,
    },
  ],
};

void main() {
  group('tile values from readings', () {
    final sample = summarizeTelemetry(fixture(), AtlasRange.day, tick);
    double? at(String id) => sample.latest(id);

    test('the latest value of each field, in its unit', () {
      expect(at('battery'), closeTo(4.226, 1e-9));
      expect(at('noise'), -97);
      expect(at('uptime'), 1800);
      expect(at('temperature'), 15.2);
      expect(at('signal'), 12);
      expect(sample.rssi, -20);
      expect(sample.latestAt, hour(4));
      expect(sample.readings, 2);
    });

    test('counters are rates over counterSpanSecs, not the bucket', () {
      expect(sample.airtimeTx, closeTo(1, 1e-9));
      expect(sample.airtimeRx, closeTo(10, 1e-9));
      expect(at('airtime'), closeTo(11, 1e-9));
      expect(at('packets'), closeTo(600, 1e-9));
      expect(sample.sent, closeTo(60, 1e-9));
      expect(at('errors'), closeTo(18, 1e-9));
    });

    test(
      'a point without counters adds no airtime, and a reboot shows as a drop',
      () {
        expect(sample.values['airtime'], hasLength(1));
        expect(sample.values['uptime'], [500000, 1800]);
        expect(sample.rebooted, true);
      },
    );

    test('readings with no counter pair have a count but no counter value', () {
      final none = summarizeTelemetry(
        {
          'points': [
            {'t': hour(1), 'batteryMv': 4000},
            {'t': hour(2), 'batteryMv': 4010},
          ],
        },
        AtlasRange.day,
        tick,
      );
      expect(none.readings, 2);
      expect(none.latest('airtime'), isNull);
      expect(none.latest('packets'), isNull);
      expect(none.latest('errors'), isNull);
      expect(none.rebooted, false);
    });

    test('a share over 100 percent has no value', () {
      final bad = summarizeTelemetry(
        {
          'points': [
            {
              't': hour(1),
              'airtimeTxSecs': 900.0,
              'airtimeRxSecs': 900.0,
              'counterSpanSecs': 1000,
            },
          ],
        },
        AtlasRange.day,
        tick,
      );
      expect(bad.latest('airtime'), isNull);
    });

    test('no temperature is offered when no reading has one', () {
      expect(sample.has('temperature'), true);
      final points = (fixture()['points'] as List).cast<Map<String, dynamic>>();
      final without = summarizeTelemetry(
        {
          'points': [
            for (final p in points) {...p}..remove('temperatureC'),
          ],
        },
        AtlasRange.day,
        tick,
      );
      expect(without.has('temperature'), false);
      expect(without.latest('temperature'), isNull);
    });

    test('readings older than the window are left out', () {
      final old = {
        'points': [
          {'t': hour(30), 'batteryMv': 4000},
        ],
      };
      final out = summarizeTelemetry(old, AtlasRange.day, tick);
      expect(out.latest('battery'), isNull);
      expect(out.latestAt, isNull);
      expect(out.readings, 0);
      expect(
        summarizeTelemetry(old, AtlasRange.threeDays, tick).latest('battery'),
        4,
      );
    });

    test('uptime shows at most two units', () {
      expect(shortUptime(164 * 86400 + 12 * 3600 + 7 * 60), '164d 12h');
      expect(shortUptime(12 * 3600 + 7 * 60), '12h 7m');
      expect(shortUptime(7 * 60), '7m');
    });
  });

  group('sensor tiles', () {
    Map<String, dynamic> at(int h, List<Map<String, dynamic>> sensors) => {
      't': hour(h),
      'readings': 1,
      'sensors': sensors,
    };
    TelemetrySample read(List<Map<String, dynamic>> points) =>
        summarizeTelemetry({'points': points}, AtlasRange.day, tick);

    test('readings without sensors have none', () {
      final sample = summarizeTelemetry(fixture(), AtlasRange.day, tick);
      for (final tile in sensorTileIds) {
        expect(sample.has(tile), false, reason: tile);
        expect(sample.latest(tile), isNull, reason: tile);
      }
      expect(sample.gasIsIaq, false);
      expect(sample.latest('battery'), closeTo(4.226, 1e-9));
    });

    test('each reads its field from the server example', () {
      final sample = read([
        at(2, [
          {
            'channel': 2,
            'temperatureC': 21.4,
            'humidityPct': 45.5,
            'pressureHpa': 1013.2,
            'iaq': 50,
            'iaqAccuracy': 3,
          },
          {'channel': 3, 'voltageV': 8.7, 'currentA': 0.122, 'powerW': 1.061},
        ]),
      ]);
      expect(sample.latest('humidity'), 45.5);
      expect(sample.latest('pressure'), 1013.2);
      expect(sample.latest('gas'), 50);
      expect(sample.gasIsIaq, true);
      expect(sample.latest('sensorVoltage'), 8.7);
      expect(sample.latest('current'), 0.122);
      expect(sample.latest('power'), 1.061);
      expect(sample.times['power'], [hour(2)]);
      // Sensor temperature is not the repeater's own.
      expect(sample.has('temperature'), false);
    });

    test('the lowest channel in the window is the one followed', () {
      final sample = read([
        at(3, [
          {'channel': 4, 'humidityPct': 70},
        ]),
        at(2, [
          {'channel': 2, 'humidityPct': 40},
          {'channel': 4, 'humidityPct': 71},
        ]),
        at(1, [
          {'channel': 4, 'humidityPct': 72},
        ]),
      ]);
      expect(sample.values['humidity'], [40]);
      expect(sample.times['humidity'], [hour(2)]);
    });

    test('gas is kilohms from a channel with no air quality index', () {
      final sample = read([
        at(2, [
          {'channel': 2, 'gasOhms': 50000},
        ]),
        at(1, [
          {'channel': 2, 'gasOhms': 52500},
          {'channel': 3, 'iaq': 80},
        ]),
      ]);
      expect(sample.gasIsIaq, false);
      expect(sample.values['gas'], [50, 52.5]);
    });

    test('gas follows the index when its channel reports one', () {
      final sample = read([
        at(2, [
          {'channel': 2, 'gasOhms': 50000},
          {'channel': 1, 'iaq': 75},
        ]),
        at(1, [
          {'channel': 1, 'iaq': 80, 'gasOhms': 61000},
        ]),
      ]);
      expect(sample.gasIsIaq, true);
      expect(sample.values['gas'], [75, 80]);
    });

    test('the newest index gives the gas tile its accuracy', () {
      final sample = read([
        at(1, [
          {'channel': 1, 'iaq': 80, 'iaqAccuracy': 1},
        ]),
        at(3, [
          {'channel': 1, 'iaq': 75, 'iaqAccuracy': 3},
        ]),
        at(2, [
          {'channel': 1, 'iaq': 78, 'iaqAccuracy': 2},
        ]),
      ]);
      expect(sample.gasIsIaq, true);
      expect(sample.gasIaqAccuracy, 1);
    });

    test('raw gas has no accuracy', () {
      final sample = read([
        at(1, [
          {'channel': 2, 'gasOhms': 50000, 'iaqAccuracy': 3},
          {'channel': 3, 'iaq': 80, 'iaqAccuracy': 3},
        ]),
      ]);
      expect(sample.gasIsIaq, false);
      expect(sample.gasIaqAccuracy, isNull);
      expect(read([]).gasIaqAccuracy, isNull);
    });

    test('an accuracy that is missing or makes no sense is none', () {
      for (final odd in [null, 4, -1, 2.5, '3']) {
        final sample = read([
          at(2, [
            {'channel': 1, 'iaq': 75, 'iaqAccuracy': 3},
          ]),
          at(1, [
            {'channel': 1, 'iaq': 80, 'iaqAccuracy': ?odd},
          ]),
        ]);
        expect(sample.gasIsIaq, true, reason: '$odd');
        expect(sample.gasIaqAccuracy, isNull, reason: '$odd');
      }
    });

    test('odd sensor shapes are skipped', () {
      final sample = read([
        {'t': hour(2), 'sensors': 'none'},
        {'t': hour(1), 'sensors': null},
        at(1, [
          {'humidityPct': 40},
          {'channel': 2, 'humidityPct': 'wet'},
        ]),
      ]);
      expect(sample.has('humidity'), false);
      expect(sample.readings, 3);
    });
  });

  group('dots or a line', () {
    test('under eight readings draws dots', () {
      expect(useDots([null, 1, null, 2, 3]), true);
      expect(useDots(List<double?>.filled(7, 1)), true);
    });
    test('eight or more draws a line', () {
      expect(useDots(List<double?>.filled(8, 1)), false);
      expect(useDots(List<double?>.generate(72, (i) => i.toDouble())), false);
    });
  });

  group('range mapping', () {
    test('24h is 24h', () {
      expect(telemetryRequest(AtlasRange.day, false).range, '24h');
      expect(telemetryRequest(AtlasRange.day, true).range, '24h');
    });
    test('3d is 72h with the flag, a trimmed week without it', () {
      expect(telemetryRequest(AtlasRange.threeDays, true).range, '72h');
      expect(telemetryRequest(AtlasRange.threeDays, false).range, '168h');
      final week = {
        'points': [
          {'t': hour(100), 'batteryMv': 3000},
          {'t': hour(60), 'batteryMv': 3900},
        ],
      };
      final sample = summarizeTelemetry(week, AtlasRange.threeDays, tick);
      expect(sample.values['battery'], [3.9]);
    });
    test('7d is a week of hourly readings, flag or not', () {
      for (final flag in [true, false]) {
        expect(telemetryRequest(AtlasRange.week, flag), (
          range: '168h',
          interval: '1h',
        ));
      }
      final week = {
        'points': [
          {'t': hour(170), 'batteryMv': 3000},
          {'t': hour(160), 'batteryMv': 3900},
        ],
      };
      final sample = summarizeTelemetry(week, AtlasRange.week, tick);
      expect(sample.values['battery'], [3.9]);
    });
  });

  group('when the tab appears', () {
    final points = {
      'points': [
        {'t': hour(1)},
      ],
    };
    test('readings in the last 30 days', () {
      expect(
        hasTelemetryTab(typeName: 'Repeater', polling: true, readings: points),
        true,
      );
    });
    test('or a node polling route that says polled', () {
      expect(
        hasTelemetryTab(
          typeName: 'Room Server',
          polling: true,
          readings: {'points': <dynamic>[]},
          poller: {'polled': true},
        ),
        true,
      );
    });
    test('not for neither, another type, or polling off', () {
      expect(
        hasTelemetryTab(
          typeName: 'Repeater',
          polling: true,
          readings: {'points': <dynamic>[]},
          poller: {'polled': false},
        ),
        false,
      );
      expect(
        hasTelemetryTab(typeName: 'Companion', polling: true, readings: points),
        false,
      );
      expect(
        hasTelemetryTab(typeName: 'Repeater', polling: false, readings: points),
        false,
      );
    });
  });

  group('pins', () {
    Map<String, dynamic> pin([Map<String, dynamic> extra = const {}]) => {
      'kind': 'node',
      'id': nodeId,
      'publicKey': key,
      'name': 'Hill',
      ...extra,
    };
    AtlasPin parsed(Map<String, dynamic> raw) => parseAtlas(
      jsonEncode({
        'version': 2,
        'range': '24h',
        'pins': [raw],
      }),
    ).pins.single;

    test('keep a valid layout and the telemetry view', () {
      final p = parsed(
        pin({
          'view': 'telemetry',
          'telemetryTiles': ['signal', 'errors', 'packets', 'battery'],
        }),
      );
      expect(p.view, AtlasView.telemetry);
      expect(p.homeView, AtlasView.telemetry);
      expect(p.telemetryTiles, ['signal', 'errors', 'packets', 'battery']);
      expect(p.toJson()['telemetryTiles'], p.telemetryTiles);
      expect(p.toJson()['view'], 'telemetry');
    });

    test('are stored only when they differ from the default', () {
      expect(
        parsed(pin({'telemetryTiles': defaultTelemetryTiles})).telemetryTiles,
        isNull,
      );
      final p = parsed(pin()).withTelemetryTiles(defaultTelemetryTiles);
      expect(p.toJson().containsKey('telemetryTiles'), false);
      expect(
        p.withTelemetryTiles([
          'battery',
          'noise',
          'uptime',
          'errors',
        ]).telemetryTiles,
        ['battery', 'noise', 'uptime', 'errors'],
      );
    });

    test('unknown, repeated or short tile lists fall back to the default', () {
      for (final bad in [
        ['battery', 'noise', 'uptime', 'queue'],
        ['battery', 'battery', 'uptime', 'noise'],
        ['battery', 'noise', 'uptime'],
        'battery',
      ]) {
        expect(parsed(pin({'telemetryTiles': bad})).telemetryTiles, isNull);
      }
    });

    test('take the sensor tiles', () {
      const tiles = ['humidity', 'pressure', 'gas', 'power'];
      expect(parsed(pin({'telemetryTiles': tiles})).telemetryTiles, tiles);
      const more = ['current', 'sensorVoltage', 'battery', 'noise'];
      expect(parsed(pin({'telemetryTiles': more})).telemetryTiles, more);
      expect(parsed(pin()).withTelemetryTiles(more).telemetryTiles, more);
      final server = parseServerAtlas({
        'revision': 3,
        'range': '24h',
        'pins': [
          pin({'telemetryTiles': tiles}),
        ],
      })!;
      expect(server.atlas.pins.single.telemetryTiles, tiles);
      expect(hasSensorTile(tiles), true);
      expect(hasSensorTile(defaultTelemetryTiles), false);
      expect(hasSensorTile(null), false);
    });

    test('survive an export and an import', () {
      final p = parsed(
        pin({
          'view': 'telemetry',
          'telemetryTiles': ['temperature', 'noise', 'uptime', 'airtime'],
        }),
      );
      final back = readAtlasFile(atlasFile(SavedAtlas(pins: [p])))!;
      expect(back.atlas.pins.single.toJson(), p.toJson());
    });

    test('come from the server copy too', () {
      final server = parseServerAtlas({
        'revision': 3,
        'range': '24h',
        'pins': [
          pin({
            'view': 'telemetry',
            'telemetryTiles': ['noise', 'battery', 'uptime', 'airtime'],
          }),
        ],
      })!;
      expect(server.atlas.pins.single.view, AtlasView.telemetry);
      expect(server.atlas.pins.single.telemetryTiles, [
        'noise',
        'battery',
        'uptime',
        'airtime',
      ]);
    });

    test('an observer pin ignores them', () {
      final p = parseAtlas(
        jsonEncode({
          'version': 2,
          'pins': [
            {
              'kind': 'observer',
              'observerId': '44444444-4444-4444-8444-444444444444',
              'name': 'Roof',
              'telemetryTiles': ['noise', 'battery', 'uptime', 'airtime'],
            },
          ],
        }),
      ).pins.single;
      expect(p.toJson().containsKey('telemetryTiles'), false);
    });
  });

  group('PUT body', () {
    final saved = SavedAtlas(
      pins: [
        AtlasPin.node(
          id: nodeId,
          publicKey: key,
          name: 'Hill',
          telemetryTiles: const ['noise', 'battery', 'uptime', 'airtime'],
          view: AtlasView.telemetry,
        ),
        AtlasPin.node(
          id: nodeId,
          publicKey: 'cd' * 32,
          name: 'Ridge',
          view: AtlasView.heard,
        ),
      ],
    );
    List<dynamic> pins(Map<String, dynamic> body) => body['pins'] as List;

    test('a server with the flag gets both fields', () {
      final first = pins(atlasPutBody(saved, const {}, 1)).first as Map;
      expect(first['view'], 'telemetry');
      expect(first['telemetryTiles'], [
        'noise',
        'battery',
        'uptime',
        'airtime',
      ]);
    });

    test('an older server gets neither, other views stay', () {
      final out = pins(atlasPutBody(saved, const {}, 1, telemetry: false));
      expect((out[0] as Map).containsKey('view'), false);
      expect((out[0] as Map).containsKey('telemetryTiles'), false);
      expect((out[1] as Map)['view'], 'heard');
    });

    group('sensor tiles', () {
      const sensorTiles = ['battery', 'humidity', 'uptime', 'airtime'];
      final withSensor = SavedAtlas(
        pins: [
          AtlasPin.node(
            id: nodeId,
            publicKey: key,
            name: 'Hill',
            telemetryTiles: sensorTiles,
            view: AtlasView.telemetry,
          ),
          AtlasPin.node(
            id: nodeId,
            publicKey: 'cd' * 32,
            name: 'Ridge',
            telemetryTiles: const ['noise', 'battery', 'uptime', 'airtime'],
          ),
        ],
      );

      test('go to a server with the flag', () {
        final out = pins(atlasPutBody(withSensor, const {}, 1));
        expect((out[0] as Map)['telemetryTiles'], sensorTiles);
      });

      test('stay home without it, other tiles and the view still go', () {
        final out = pins(atlasPutBody(withSensor, const {}, 1, sensors: false));
        expect((out[0] as Map).containsKey('telemetryTiles'), false);
        expect((out[0] as Map)['view'], 'telemetry');
        expect((out[1] as Map)['telemetryTiles'], [
          'noise',
          'battery',
          'uptime',
          'airtime',
        ]);
      });

      test('the local copy keeps them over the server copy', () {
        final server = parseServerAtlas({
          'revision': 2,
          'range': '24h',
          'pins': [
            {
              'kind': 'node',
              'id': nodeId,
              'publicKey': key,
              'name': 'Hill',
              'view': 'telemetry',
            },
            {
              'kind': 'node',
              'id': nodeId,
              'publicKey': 'cd' * 32,
              'name': 'Ridge',
            },
          ],
        })!;
        final merged = carrySensors(server.atlas, withSensor);
        expect(merged.pins[0].telemetryTiles, sensorTiles);
        expect(merged.pins[0].view, AtlasView.telemetry);
        // Tiles the server does store are the server's to say.
        expect(merged.pins[1].telemetryTiles, isNull);
      });

      test('tiles the server sent win', () {
        final server = parseServerAtlas({
          'revision': 2,
          'range': '24h',
          'pins': [
            {
              'kind': 'node',
              'id': nodeId,
              'publicKey': key,
              'name': 'Hill',
              'telemetryTiles': ['noise', 'battery', 'uptime', 'airtime'],
            },
          ],
        })!;
        expect(
          carrySensors(server.atlas, withSensor).pins.single.telemetryTiles,
          ['noise', 'battery', 'uptime', 'airtime'],
        );
      });
    });

    test('the local copy keeps them over the server copy', () {
      final server = parseServerAtlas({
        'revision': 2,
        'range': '24h',
        'pins': [
          {'kind': 'node', 'id': nodeId, 'publicKey': key, 'name': 'Hill'},
        ],
      })!;
      final merged = carryTelemetry(server.atlas, saved);
      expect(merged.pins.single.view, AtlasView.telemetry);
      expect(merged.pins.single.telemetryTiles, [
        'noise',
        'battery',
        'uptime',
        'airtime',
      ]);
    });
  });
}
