import 'package:beacon/core/theme.dart';
import 'package:beacon/features/directory/observer_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const observerFixture = <String, dynamic>{
  'id': 'test-observer',
  'displayName': 'Hull_Hospital',
  'status': 'online',
  'iata': 'YOW',
  'observerType': 'meshcoretomqtt/1.1.0.0-622ce04',
  'softwareVersion': 'meshcoretomqtt/1.1.0.0-622ce04',
  'hardwareModel': 'Ikoka Stick-E22-30dBm (Xiao_nrf52)',
  'firmwareVersion': 'v1.17.1-4ccbf889 (Build: 26-Sep-2026)',
  'firmwareBuild': '',
  'publicKey':
      '4f5d8215ba9d2c50491b12254ef7cd6e0ed7cf75f4177627264aab287fd7e751',
  'radioFreqMhz': 910.525,
  'radioBwKhz': 62.5,
  'radioSf': 7,
  'radioCr': 5,
  'batteryLevel': 4.405,
  'uptimeSeconds': 725449,
  'observationCount': 19587,
  'statusMetadata': {
    'stats': {'noise_floor': -112.5},
  },
  'firstSeen': 1790969280000,
  'lastSeen': 1791109800000,
  'scopes': ['#can', '#onqc', '#yow'],
  'brokers': [
    {
      'name': 'mqtt1',
      'lastSeenAt': 1791109800000,
      'lastPacketAt': 1791109800000,
    },
    {
      'name': 'mqtt2',
      'lastSeenAt': 1791109800000,
      'lastPacketAt': 1791109800000,
    },
  ],
};
void main() {
  test('counts use the language\'s digit grouping', () {
    expect(groupedCount(316959), '316,959');
  });
  test('observer uptime is readable in days hours and minutes', () {
    expect(observerUptime(725449), '8d 9h 30m');
    expect(observerUptime(59), '0m');
  });
  testWidgets(
    'compact observer info keeps full identity accessible on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: ObserverInfo(
                  data: observerFixture,
                  summary: {
                    'recordedPackets': 316959,
                    'lastCompleteHour': 1204,
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('316,959'), findsOneWidget);
      expect(find.text('1,204'), findsOneWidget);
      expect(find.text('-112.5 dBm'), findsOneWidget);
      expect(find.text('LAST PACKET'), findsOneWidget);
      expect(find.text('4.41 V'), findsOneWidget);
      expect(find.text('8d 9h 30m'), findsOneWidget);
      expect(find.text('meshcoretomqtt/1.1.0.0-622ce04'), findsOneWidget);
      expect(find.textContaining('CR 4/5'), findsOneWidget);
      expect(find.text('Build'), findsNothing);
      await tester.tap(find.text('4f5d8215…fd7e751'));
      await tester.pumpAndSettle();
      expect(
        find.text(observerFixture['publicKey']! as String),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('four real broker names fit the Brokers row on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final seen = {'lastSeenAt': 1791109800000, 'lastPacketAt': 1791109800000};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ObserverInfo(
                data: {
                  ...observerFixture,
                  'brokers': [
                    for (final name in [
                      'chicago_mqtt',
                      'letsmesh',
                      'meshmapper',
                      'ottawa_regional_mqtt',
                    ])
                      {'name': name, ...seen},
                  ],
                },
                summary: const {},
              ),
            ),
          ),
        ),
      ),
    );
    for (final name in ['chicago_mqtt', 'letsmesh', 'meshmapper']) {
      expect(find.textContaining(name), findsOneWidget);
    }
    expect(find.textContaining('ottawa_regional_mqtt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('brokers that strip signal data', () {
    const hour = 3600000;
    const now = 1791109800000;
    // packetAgo: null for a broker that never delivered a packet.
    Map<String, dynamic> broker(
      String name, {
      int ago = hour,
      int? packetAgo = hour,
      bool? strips,
    }) => {
      'name': name,
      'lastSeenAt': now - ago,
      'lastPacketAt': packetAgo == null ? 0 : now - packetAgo,
      'stripsSignal': ?strips,
    };

    test('a broker is stale after a day, else strips, else ok', () {
      expect(brokerSignal(broker('broker-a'), now), BrokerSignal.ok);
      expect(
        brokerSignal(broker('broker-a', strips: false), now),
        BrokerSignal.ok,
      );
      expect(
        brokerSignal(broker('broker-a', strips: true), now),
        BrokerSignal.strips,
      );
      expect(
        brokerSignal(broker('broker-a', ago: 24 * hour), now),
        BrokerSignal.ok,
      );
      // Stale wins over stripping.
      expect(
        brokerSignal(broker('broker-a', ago: 25 * hour, strips: true), now),
        BrokerSignal.stale,
      );
      expect(brokerSignal({'name': 'broker-a'}, now), BrokerSignal.stale);
    });

    test('an observer lacks signal when every recent broker strips it', () {
      expect(observerLacksSignal([], now), isFalse);
      expect(
        observerLacksSignal([broker('broker-a', strips: true)], now),
        isTrue,
      );
      expect(
        observerLacksSignal([
          broker('broker-a', strips: true),
          broker('broker-b'),
        ], now),
        isFalse,
      );
      // A broker with no packet in the last day does not count either way.
      expect(
        observerLacksSignal([
          broker('broker-a', strips: true),
          broker('broker-b', ago: 30 * hour, packetAgo: 30 * hour),
        ], now),
        isTrue,
      );
      expect(
        observerLacksSignal([
          broker('broker-a', packetAgo: 30 * hour, strips: true),
        ], now),
        isFalse,
      );
      // Seen through status messages only: it must not keep the warning off.
      expect(
        observerLacksSignal([
          broker('broker-a', strips: true),
          broker('broker-b', packetAgo: null),
        ], now),
        isTrue,
      );
      expect(
        observerLacksSignal([
          broker('broker-a', strips: true),
          {'name': 'broker-b', 'lastSeenAt': now},
        ], now),
        isTrue,
      );
      // Packets count even when the last status is older than a day.
      expect(
        observerLacksSignal([
          broker('broker-a', ago: 30 * hour, strips: true),
        ], now),
        isTrue,
      );
      expect(
        observerLacksSignal([
          broker('broker-a', packetAgo: null, strips: true),
        ], now),
        isFalse,
      );
    });

    Future<void> pump(WidgetTester tester, List<Map<String, dynamic>> brokers) {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ObserverInfo(
                  data: {...observerFixture, 'brokers': brokers},
                  now: now,
                ),
              ),
            ),
          ),
        ),
      );
    }

    Color dot(WidgetTester tester, String name) =>
        tester.widget<Icon>(find.byKey(ValueKey('broker-dot-$name'))).color!;

    testWidgets('each broker has a line, a dot and a hint when it strips', (
      tester,
    ) async {
      await pump(tester, [
        broker('broker-a'),
        broker('broker-b', strips: true),
        broker('broker-c', ago: 30 * hour, strips: true),
      ]);
      final c = BeaconColors.of(tester.element(find.byType(ObserverInfo)));
      expect(dot(tester, 'broker-a'), c.success);
      expect(dot(tester, 'broker-b'), c.warning);
      expect(dot(tester, 'broker-c'), c.danger);
      final tops = [
        for (final name in ['broker-a', 'broker-b', 'broker-c'])
          tester.getTopLeft(find.textContaining(name)).dy,
      ];
      expect(tops[0] < tops[1] && tops[1] < tops[2], isTrue);
      expect(
        find.byKey(const ValueKey('broker-strips-broker-a')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('broker-strips-broker-c')),
        findsNothing,
      );
      // One broker still sends signal data, so the observer is not flagged.
      expect(find.byKey(const ValueKey('observer-no-signal')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('broker-strips-broker-b')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.text(
          'broker-b strips SNR and RSSI. Observations and packets that '
          'arrive through it will lack signal data. If you want it included, '
          'the administrator of that MQTT server has to change its setup.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the observer is flagged when no broker sends signal data', (
      tester,
    ) async {
      await pump(tester, [
        broker('broker-a', strips: true),
        broker('broker-b', packetAgo: null),
      ]);
      await tester.tap(find.byKey(const ValueKey('observer-no-signal')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.text(
          "None of this observer's MQTT servers send signal data (SNR and "
          'RSSI). Its observations and packets will lack it. If you want it '
          'included, the administrator of the MQTT server has to change its '
          'setup.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
