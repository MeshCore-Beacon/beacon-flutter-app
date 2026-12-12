import 'dart:io';

import 'package:beacon/core/json.dart';
import 'package:beacon/core/theme.dart';
import 'package:beacon/features/directory/node_chips.dart';
import 'package:beacon/features/directory/node_poller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const minute = 60000;
final now = DateTime.now().millisecondsSinceEpoch;

Json target({
  String? nodeId = 'n-1',
  String publicKey =
      '5be1c07a00000000000000000000000000000000000000000000000000000000',
  String? name = 'Carp Ridge',
  bool requested = false,
  String role = 'poller',
  int? rank,
  String state = 'ok',
  int misses = 0,
  int? lastOk,
  double? claimedSnr,
  double? evidenceSnr,
  int evidenceCount = 0,
  int? latestReadingAt,
  int? latestReadingRssi,
  bool latestReadingSigned = false,
  // Servers before reply RSSI and signed readings leave both keys out.
  bool oldServer = false,
}) => {
  'nodeId': nodeId,
  'publicKey': publicKey,
  'name': name,
  'requested': requested,
  'role': role,
  'rank': rank,
  'state': state,
  'misses': misses,
  'lastAttempt': lastOk,
  'lastOk': lastOk,
  'claimedSnr': claimedSnr,
  'evidenceSnr': evidenceSnr,
  'evidenceCount': evidenceCount,
  'latestReadingAt': latestReadingAt,
  if (!oldServer) ...{
    'latestReadingRssi': latestReadingRssi,
    'latestReadingSigned': latestReadingSigned,
  },
};

Json answer({
  List<Json> targets = const [],
  bool live = true,
  bool accepts = true,
  int max = 8,
  int own = 3,
  int requested = 2,
  int free = 3,
  int? receivedAt,
}) => {
  'claim': {
    'receivedAt': receivedAt ?? now - 12 * minute,
    'live': live,
    'acceptsRequests': accepts,
    'slots': {
      'max': max,
      'used': own + requested,
      'own': own,
      'requested': requested,
      'free': free,
    },
  },
  'readings24h': 212,
  'targets': targets,
};

/// Real widths: the test font draws every glyph a full em wide.
Future<void> _realFonts() async {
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
  setUpAll(BeaconTheme.load);

  Future<List<String>> pump(
    WidgetTester tester,
    Json data, {
    double width = 375,
    double textScale = 1,
  }) async {
    final opened = <String>[];
    tester.view.physicalSize = Size(width, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: BeaconTheme.all.first.data,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [NodePollerSection(data: data, onOpenNode: opened.add)],
          ),
        ),
      ),
    );
    await tester.pump();
    return opened;
  }

  List<PollerSeatKind> meter(WidgetTester tester) => tester
      .widgetList<PollerSeat>(
        find.descendant(
          of: find.byKey(const ValueKey('poller-meter')),
          matching: find.byType(PollerSeat),
        ),
      )
      .map((s) => s.kind)
      .toList();

  Color colorOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style!.color!;

  BeaconColors colors(WidgetTester tester) =>
      BeaconColors.of(tester.element(find.byType(NodePollerSection)));

  test('seats run own, requested, free, then not offered', () {
    expect(pollerSeats({'max': 4, 'own': 1, 'requested': 1, 'free': 1}), [
      PollerSeatKind.own,
      PollerSeatKind.requested,
      PollerSeatKind.free,
      PollerSeatKind.notOffered,
    ]);
    // Never more seats than the radio has.
    expect(pollerSeats({'max': 2, 'own': 3, 'requested': 1, 'free': 0}), [
      PollerSeatKind.own,
      PollerSeatKind.own,
    ]);
    expect(pollerSeats({}), isEmpty);
  });

  testWidgets('the slots section shows the count, meter and legend', (
    tester,
  ) async {
    await pump(tester, answer());
    expect(find.text('SLOTS'), findsOneWidget);
    expect(find.text('5 / 8', findRichText: true), findsOneWidget);
    expect(find.text('slots used'), findsOneWidget);
    expect(meter(tester), [
      ...List.filled(3, PollerSeatKind.own),
      ...List.filled(2, PollerSeatKind.requested),
      ...List.filled(3, PollerSeatKind.free),
    ]);
    expect(find.bySemanticsLabel('5 of 8 slots used'), findsOneWidget);
    expect(find.text('3 own'), findsOneWidget);
    expect(find.text('2 requested'), findsOneWidget);
    expect(find.text('3 free'), findsOneWidget);
    expect(find.textContaining('not offered'), findsNothing);
    expect(find.text('Last claim 12m ago', findRichText: true), findsOneWidget);
    expect(find.text('Requests accepting', findRichText: true), findsOneWidget);
    expect(
      find.text('Readings in 24 h 212', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('slots the radio holds back are drawn as not offered', (
    tester,
  ) async {
    await pump(tester, answer(free: 1, accepts: false));
    expect(meter(tester), [
      ...List.filled(3, PollerSeatKind.own),
      ...List.filled(2, PollerSeatKind.requested),
      PollerSeatKind.free,
      ...List.filled(2, PollerSeatKind.notOffered),
    ]);
    expect(find.text('1 free'), findsOneWidget);
    expect(find.text('2 not offered'), findsOneWidget);
    expect(
      find.text('Requests not accepting', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a stale claim warns and dims the meter and the cards', (
    tester,
  ) async {
    await pump(
      tester,
      answer(live: false, receivedAt: now - 180 * minute, targets: [target()]),
    );
    const line = 'Not currently polling. Last claim 3h ago.';
    expect(colorOf(tester, line), colors(tester).warning);
    expect(
      find.textContaining('Last claim', findRichText: true),
      findsOneWidget,
    );
    double opacity(Finder of) => tester
        .widget<Opacity>(
          find.ancestor(of: of, matching: find.byType(Opacity)).first,
        )
        .opacity;
    expect(opacity(find.byKey(const ValueKey('poller-meter'))), lessThan(1));
    expect(opacity(find.text('Carp Ridge')), lessThan(1));

    await pump(tester, answer(targets: [target()]));
    expect(opacity(find.byKey(const ValueKey('poller-meter'))), 1);
    expect(opacity(find.text('Carp Ridge')), 1);
  });

  testWidgets('a card names the repeater and tags its origin and role', (
    tester,
  ) async {
    await pump(
      tester,
      answer(
        targets: [
          target(name: 'Own Poller', publicKey: 'a1'),
          target(
            name: 'Asked Standby',
            publicKey: 'a2',
            requested: true,
            role: 'standby',
            rank: 2,
          ),
          target(name: null, publicKey: 'c4470b19ffff', role: 'unassigned'),
        ],
      ),
    );
    expect(find.text('REPEATERS IT POLLS'), findsOneWidget);
    final c = colors(tester);
    expect(colorOf(tester, 'Own Poller'), c.primary);
    expect(find.text('OWN'), findsNWidgets(2));
    expect(colorOf(tester, 'REQUESTED'), c.primary);
    expect(colorOf(tester, 'POLLER'), pollerColor);
    expect(find.text('STANDBY 2'), findsOneWidget);
    expect(find.text('NOT ASSIGNED'), findsOneWidget);
    final unnamed = tester.widget<Text>(find.text('c4470b19'));
    expect(unnamed.style!.fontStyle, FontStyle.italic);
    expect(unnamed.style!.color, c.dim);
  });

  testWidgets('each poll state has its own line', (tester) async {
    final states = {
      'ok': 'Answering',
      'pending': 'Waiting for the first poll',
      'no_reply': 'No reply, 3 in a row',
      'not_direct': 'Not in direct range',
      'login_failed': 'Login failed',
      'admin_stop': 'Stopped: repeater gave admin access',
      'brand_new': 'brand_new',
    };
    await pump(
      tester,
      answer(
        targets: [
          for (final state in states.keys)
            target(name: 'r-$state', publicKey: state, state: state, misses: 3),
          target(name: 'quiet', publicKey: 'quiet', state: ''),
        ],
      ),
    );
    final c = colors(tester);
    expect(
      {for (final text in states.values) text: colorOf(tester, text)},
      {
        'Answering': c.success,
        'Waiting for the first poll': c.muted,
        'No reply, 3 in a row': c.warning,
        'Not in direct range': c.danger,
        'Login failed': c.danger,
        'Stopped: repeater gave admin access': c.danger,
        'brand_new': c.muted,
      },
    );
    // An empty state draws no line: the card holds only its other texts.
    final quiet = find.descendant(
      of: find.byKey(const ValueKey('poller-target-quiet')),
      matching: find.byType(Text),
    );
    final answering = find.descendant(
      of: find.byKey(const ValueKey('poller-target-ok')),
      matching: find.byType(Text),
    );
    expect(quiet.evaluate().length, answering.evaluate().length - 1);
  });

  testWidgets('a feed without signal data is named above the slots', (
    tester,
  ) async {
    await pump(tester, answer());
    expect(find.byKey(const ValueKey('poller-signal-missing')), findsNothing);

    await pump(tester, {
      ...answer(),
      'signalMissing': true,
      'strippingBrokers': ['broker-a'],
    });
    expect(find.text('Polling without signal data'), findsOneWidget);
    expect(
      find.text("This observer's MQTT server strips SNR and RSSI: broker-a"),
      findsOneWidget,
    );
    expect(
      find.text(
        'It can still poll. For a repeater it heard without signal data, it is '
        'only picked when no healthy observer with signal data can hear that '
        'repeater. Otherwise it stands by as backup.',
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Polling without signal data')).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('poller-meter'))).dy,
      ),
    );

    await pump(tester, {
      ...answer(),
      'signalMissing': true,
      'strippingBrokers': ['broker-a', 'broker-b'],
    });
    expect(
      find.text(
        "This observer's MQTT servers strip SNR and RSSI: broker-a, broker-b",
      ),
      findsOneWidget,
    );

    // The flag without names, and on an observer with no claim.
    await pump(tester, {'claim': null, 'targets': [], 'signalMissing': true});
    expect(
      find.text("This observer's MQTT server strips SNR and RSSI."),
      findsOneWidget,
    );
    expect(find.textContaining('stands by as backup'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the election line is left out off this server\'s election', (
    tester,
  ) async {
    const flags = {
      'signalMissing': true,
      'strippingBrokers': ['broker-a'],
    };
    Future<void> expectNoElectionLine() async {
      expect(find.text('Polling without signal data'), findsOneWidget);
      expect(
        find.text("This observer's MQTT server strips SNR and RSSI: broker-a"),
        findsOneWidget,
      );
      expect(find.textContaining('stands by as backup'), findsNothing);
      expect(tester.takeException(), isNull);
    }

    // Local mode: repeaters but no claim.
    await pump(tester, {
      'claim': null,
      'readings24h': 4,
      'targets': [target()],
      ...flags,
    });
    expect(find.byKey(const ValueKey('poller-local-note')), findsOneWidget);
    await expectNoElectionLine();

    // A claim made for another server.
    final base = answer(targets: [target()]);
    await pump(tester, {
      ...base,
      'claim': {...object(base['claim']), 'foreign': true},
      ...flags,
    });
    await expectNoElectionLine();
  });

  testWidgets('adverts heard without signal data say so', (tester) async {
    await pump(tester, answer(targets: [target(evidenceCount: 7)]));
    expect(find.text('Heard directly 7 times, no signal data'), findsOneWidget);
    await pump(tester, answer(targets: [target(evidenceCount: 1)]));
    expect(find.text('Heard directly 1 time, no signal data'), findsOneWidget);
  });

  testWidgets('the stats and evidence lines fill in or say never', (
    tester,
  ) async {
    await pump(
      tester,
      answer(
        targets: [
          target(
            publicKey: 'full',
            lastOk: now - 14 * minute,
            latestReadingAt: now - 21 * minute,
            claimedSnr: 11.25,
            evidenceSnr: 10.4,
            evidenceCount: 22,
          ),
        ],
      ),
    );
    final c = colors(tester);
    expect(find.text('LAST REPLY'), findsOneWidget);
    expect(find.text('SNR'), findsOneWidget);
    expect(find.text('READING'), findsOneWidget);
    expect(find.text('14m ago'), findsOneWidget);
    expect(find.text('21m ago'), findsOneWidget);
    expect(colorOf(tester, '11.25'), c.success);
    expect(find.text('22 adverts heard, 10.40 dB'), findsOneWidget);

    await pump(
      tester,
      answer(targets: [target(evidenceSnr: 3, evidenceCount: 1)]),
    );
    expect(find.text('1 advert heard, 3.00 dB'), findsOneWidget);

    await pump(tester, answer(targets: [target(claimedSnr: 7.5)]));
    expect(colorOf(tester, '7.50'), c.warning);
    expect(find.text('never'), findsNWidgets(2));
    expect(find.text('No adverts heard from it'), findsOneWidget);

    await pump(tester, answer(targets: [target(claimedSnr: -4.5)]));
    expect(colorOf(tester, '-4.50'), c.danger);

    // No SNR and no RSSI: both stats show the placeholder.
    await pump(tester, answer(targets: [target()]));
    expect(find.text('—'), findsNWidgets(2));
  });

  group('reply RSSI and signed readings', () {
    testWidgets('RSSI sits between SNR and Reading, uncoloured', (
      tester,
    ) async {
      await pump(
        tester,
        answer(
          targets: [
            target(
              claimedSnr: 11.25,
              latestReadingAt: now - 21 * minute,
              latestReadingRssi: -87,
            ),
          ],
        ),
      );
      expect(find.text('RSSI'), findsOneWidget);
      expect(find.text('-87'), findsOneWidget);
      expect(colorOf(tester, '-87'), colors(tester).normal);
      double x(String text) => tester.getTopLeft(find.text(text)).dx;
      expect(x('SNR'), lessThan(x('RSSI')));
      expect(x('RSSI'), lessThan(x('READING')));

      await pump(
        tester,
        answer(targets: [target(claimedSnr: -4.5, latestReadingRssi: -112)]),
      );
      expect(colorOf(tester, '-112'), colors(tester).normal);
    });

    testWidgets('a null or missing RSSI shows the placeholder', (tester) async {
      await pump(tester, answer(targets: [target(claimedSnr: 7.5)]));
      expect(find.text('RSSI'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      await pump(
        tester,
        answer(targets: [target(claimedSnr: 7.5, oldServer: true)]),
      );
      expect(find.text('RSSI'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    });

    const signedTag = ValueKey('reading-signed');

    testWidgets('a signed reading gets a Signed chip beside Own', (
      tester,
    ) async {
      await pump(
        tester,
        answer(
          targets: [
            target(latestReadingAt: now - 21 * minute),
            target(
              publicKey: 'old',
              latestReadingAt: now - 21 * minute,
              oldServer: true,
            ),
          ],
        ),
      );
      expect(find.byKey(signedTag), findsNothing);
      expect(find.text('SIGNED'), findsNothing);

      await pump(
        tester,
        answer(
          targets: [
            target(
              latestReadingAt: now - 21 * minute,
              latestReadingSigned: true,
            ),
          ],
        ),
      );
      final chip = find.descendant(
        of: find.byKey(signedTag),
        matching: find.text('SIGNED'),
      );
      expect(chip, findsOneWidget);
      expect(colorOf(tester, 'SIGNED'), colors(tester).success);
      expect(find.textContaining('✓'), findsNothing);
      // In the top-right tag group with Own and the role, not in the stat row.
      final own = tester.getRect(find.text('OWN'));
      final role = tester.getRect(find.text('POLLER'));
      final at = tester.getRect(chip);
      expect(at.top, lessThan(tester.getTopLeft(find.text('READING')).dy));
      expect(at.left > role.right || at.top >= own.bottom, isTrue);
      expect(find.text('21m ago'), findsOneWidget);
    });

    testWidgets('the Signed chip has a label and a tap explains it', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final opened = await pump(
        tester,
        answer(
          targets: [
            target(
              latestReadingAt: now - 21 * minute,
              latestReadingSigned: true,
            ),
          ],
        ),
      );
      final node = tester.getSemantics(find.bySemanticsLabel('Signed reading'));
      expect(node.hint, contains('checked the signature'));
      await tester.tap(find.byKey(signedTag));
      await tester.pump(const Duration(milliseconds: 300));
      // The tap explains the chip; it does not open the repeater.
      expect(opened, isEmpty);
      expect(
        find.text(
          'This reading was signed by the observer with its own key, and this '
          'site checked the signature. That confirms it really came from this '
          "observer and wasn't changed on the way here.",
        ),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 13));
      handle.dispose();
    });

    testWidgets('four stats fit a 320 pt phone, large text too', (
      tester,
    ) async {
      for (final scale in [1.0, 1.5, 2.0]) {
        await pump(
          tester,
          answer(
            targets: [
              target(
                lastOk: now - 400 * 24 * 60 * minute,
                latestReadingAt: now - 400 * 24 * 60 * minute,
                claimedSnr: -12.75,
                latestReadingRssi: -120,
                latestReadingSigned: true,
              ),
            ],
          ),
          width: 320,
          textScale: scale,
        );
        expect(tester.takeException(), isNull, reason: 'text scale $scale');
        expect(find.byKey(signedTag), findsOneWidget);
      }
    });

    testWidgets('a long name with Own, role and Signed fits 320 pt', (
      tester,
    ) async {
      await _realFonts();
      for (final scale in [1.0, 1.5, 2.0]) {
        for (final role in ['poller', 'standby', 'unassigned']) {
          await pump(
            tester,
            answer(
              targets: [
                target(
                  name: 'A very long repeater name that keeps going ' * 2,
                  role: role,
                  rank: 2,
                  latestReadingAt: now - 21 * minute,
                  latestReadingSigned: true,
                ),
              ],
            ),
            width: 320,
            textScale: scale,
          );
          expect(tester.takeException(), isNull, reason: '$role at $scale');
          final card = tester.getRect(
            find.byKey(ValueKey('poller-target-${target()['publicKey']}')),
          );
          final name = tester.getRect(
            find.textContaining('A very long repeater name'),
          );
          final tags = [
            find.text('OWN'),
            find.byKey(signedTag),
          ].map(tester.getRect);
          for (final tag in tags) {
            expect(tag.right, lessThanOrEqualTo(card.right), reason: role);
            expect(tag.left, greaterThan(name.right), reason: role);
          }
          // The name keeps room to show some of itself.
          expect(name.width, greaterThan(40), reason: '$role at $scale');
        }
      }
    });
  });

  testWidgets('empty states', (tester) async {
    await pump(tester, {'claim': null, 'readings24h': 0, 'targets': []});
    expect(find.text('This radio has no polling claim.'), findsOneWidget);
    expect(find.byType(PollerSeat), findsNothing);
    expect(find.text('REPEATERS IT POLLS'), findsNothing);

    await pump(tester, answer(own: 0, requested: 0, free: 8));
    expect(find.text('It polls no repeaters yet.'), findsOneWidget);
    expect(find.text('0 / 8', findRichText: true), findsOneWidget);
  });

  testWidgets('the poll interval shows only when the claim reports one', (
    tester,
  ) async {
    Json withInterval(Object? minutes) {
      final data = answer();
      return {
        ...data,
        'claim': {...object(data['claim']), 'pollIntervalMinutes': minutes},
      };
    }

    await pump(tester, withInterval(60));
    expect(
      find.text('Poll interval every hour', findRichText: true),
      findsOneWidget,
    );
    await pump(tester, withInterval(45));
    expect(
      find.text('Poll interval every 45 min', findRichText: true),
      findsOneWidget,
    );
    await pump(tester, withInterval(null));
    expect(
      find.textContaining('Poll interval', findRichText: true),
      findsNothing,
    );
    await pump(tester, answer(max: 12, own: 5, requested: 4, free: 3));
    expect(find.bySemanticsLabel('9 of 12 slots used'), findsOneWidget);
  });

  testWidgets('a large readings count is shortened', (tester) async {
    await pump(tester, {...answer(), 'readings24h': 14732});
    expect(
      find.text('Readings in 24 h 14.7k', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a repeater\'s name is the control a screen reader gets', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final opened = await pump(
      tester,
      answer(
        targets: [
          target(name: 'Known', publicKey: 'k1', nodeId: 'node-9'),
          target(name: 'Unknown', publicKey: 'k2', nodeId: null),
        ],
      ),
    );
    final known = tester.getSemantics(find.bySemanticsLabel('Known'));
    expect(known.label, 'Known');
    expect(known.flagsCollection.isButton, isTrue);
    expect(known.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    final unknown = tester.getSemantics(find.bySemanticsLabel('Unknown'));
    expect(unknown.label, 'Unknown');
    expect(unknown.flagsCollection.isButton, isFalse);
    expect(unknown.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    tester.semantics.tap(find.semantics.byLabel('Known'));
    expect(opened, ['node-9']);
    handle.dispose();
  });

  testWidgets('only a card with a node opens it', (tester) async {
    final opened = await pump(
      tester,
      answer(
        targets: [
          target(name: 'Known', publicKey: 'k1', nodeId: 'node-9'),
          target(name: 'Unknown', publicKey: 'k2', nodeId: null),
        ],
      ),
    );
    await tester.tap(find.text('Unknown'));
    expect(opened, isEmpty);
    await tester.tap(find.text('Known'));
    expect(opened, ['node-9']);
  });

  testWidgets('long names fit an iPhone-width screen', (tester) async {
    for (final width in [320.0, 375.0]) {
      await pump(
        tester,
        answer(
          max: 16,
          free: 4,
          targets: [
            target(
              name: 'A very long repeater name that keeps going ' * 3,
              requested: true,
              role: 'unassigned',
              state: 'admin_stop',
              lastOk: now - 400 * 24 * 60 * minute,
              latestReadingAt: now - 400 * 24 * 60 * minute,
              claimedSnr: -12.75,
              evidenceSnr: -10.25,
              evidenceCount: 123456,
            ),
          ],
        ),
        width: width,
      );
      expect(tester.takeException(), isNull);
    }
  });

  group('signed and foreign claims', () {
    Json withClaim(Map<String, Object?> more, [Json? base]) {
      final data = base ?? answer();
      return {
        ...data,
        'claim': {...object(data['claim']), ...more},
      };
    }

    testWidgets('a signed claim gets a green chip whose tap explains it', (
      tester,
    ) async {
      await pump(tester, withClaim({'signed': true, 'foreign': false}));
      expect(find.text('SIGNED'), findsOneWidget);
      expect(find.text('FOREIGN'), findsNothing);
      final chip = tester.widget<NodeChip>(
        find.byKey(const ValueKey('chip-signed')),
      );
      expect(chip.color, colors(tester).success);
      await tester.tap(find.text('SIGNED'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('checked the signature'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 13));
    });

    testWidgets('no chip for an unsigned claim or an older server', (
      tester,
    ) async {
      await pump(tester, withClaim({'signed': false}));
      expect(find.text('SIGNED'), findsNothing);
      await pump(tester, answer());
      expect(find.text('SIGNED'), findsNothing);
      expect(find.text('FOREIGN'), findsNothing);
    });

    testWidgets(
      'a foreign claim is not tagged again and hides the request seats',
      (tester) async {
        await pump(
          tester,
          withClaim({
            'signed': true,
            'foreign': true,
          }, answer(own: 2, requested: 0, free: 0, accepts: false)),
        );
        // The header's Foreign poller chip already says it.
        expect(find.text('SIGNED'), findsOneWidget);
        expect(find.text('FOREIGN'), findsNothing);
        expect(find.byKey(const ValueKey('chip-foreign')), findsNothing);
        expect(find.text('2 own'), findsOneWidget);
        expect(find.textContaining('requested'), findsNothing);
        expect(find.textContaining('free'), findsNothing);
        expect(find.textContaining('not offered'), findsNothing);
        expect(
          find.textContaining('Requests', findRichText: true),
          findsNothing,
        );
      },
    );

    testWidgets('a foreign claim\'s cards carry no role tag', (tester) async {
      final base = answer(
        own: 1,
        requested: 0,
        free: 0,
        accepts: false,
        targets: [target(role: 'unassigned')],
      );
      await pump(tester, base);
      expect(find.text('NOT ASSIGNED'), findsOneWidget);
      await pump(tester, withClaim({'foreign': true}, base));
      // Every target of a foreign claim is unassigned here, so the tag says nothing.
      expect(find.text('NOT ASSIGNED'), findsNothing);
      // Its claim's origin is not ours to show; the reading says nothing here.
      expect(find.text('OWN'), findsNothing);
    });

    testWidgets('a claimed observer\'s origin tag ignores the reading', (
      tester,
    ) async {
      await pump(
        tester,
        answer(
          targets: [
            {
              ...target(publicKey: 'a1', requested: true),
              'latestReadingRequested': false,
            },
            {...target(publicKey: 'a2'), 'latestReadingRequested': true},
          ],
        ),
      );
      Finder inCard(String key, String text) => find.descendant(
        of: find.byKey(ValueKey('poller-target-$key')),
        matching: find.text(text),
      );
      expect(inCard('a1', 'REQUESTED'), findsOneWidget);
      expect(inCard('a1', 'OWN'), findsNothing);
      expect(inCard('a2', 'OWN'), findsOneWidget);
      expect(inCard('a2', 'REQUESTED'), findsNothing);
      expect(find.byKey(const ValueKey('origin-from-reading')), findsNothing);
    });

    testWidgets('a foreign claim\'s origin tag comes from the reading', (
      tester,
    ) async {
      Json foreign(Json t) => withClaim({
        'foreign': true,
      }, answer(own: 1, requested: 0, free: 0, accepts: false, targets: [t]));
      final tag = find.byKey(const ValueKey('origin-from-reading'));

      final handle = tester.ensureSemantics();
      await pump(
        tester,
        foreign({...target(), 'latestReadingRequested': true}),
      );
      expect(find.text('REQUESTED'), findsOneWidget);
      expect(find.text('OWN'), findsNothing);
      expect(colorOf(tester, 'REQUESTED'), colors(tester).primary);
      expect(tag, findsOneWidget);
      const explain = 'From this observer\'s last signed reading.';
      expect(tester.widget<Tooltip>(tag).message, explain);
      final node = tester.getSemantics(find.bySemanticsLabel('Requested'));
      expect(node.hint, explain);
      handle.dispose();

      await pump(
        tester,
        foreign({...target(), 'latestReadingRequested': false}),
      );
      expect(find.text('OWN'), findsOneWidget);
      expect(find.text('REQUESTED'), findsNothing);
      expect(colorOf(tester, 'OWN'), colors(tester).normal);
      expect(tag, findsOneWidget);

      // The claim's own flag is not used, whatever it says.
      await pump(
        tester,
        foreign({...target(requested: true), 'latestReadingRequested': null}),
      );
      expect(find.text('OWN'), findsNothing);
      expect(find.text('REQUESTED'), findsNothing);
      expect(tag, findsNothing);
    });

    testWidgets('the claim\'s Signed chip sits right of the slot count', (
      tester,
    ) async {
      await pump(tester, withClaim({'signed': true}));
      final chip = tester.getRect(find.byKey(const ValueKey('chip-signed')));
      final count = tester.getRect(find.text('slots used'));
      expect(chip.left, greaterThan(count.right));
      expect(
        chip.center.dy,
        inInclusiveRange(count.top - 12, count.bottom + 12),
      );
    });

    testWidgets('no claim but foreign readings: the tag and the count', (
      tester,
    ) async {
      await pump(tester, {
        'claim': null,
        'readings24h': 30,
        'foreignReadings24h': 30,
        'targets': [],
      });
      expect(find.byKey(const ValueKey('chip-foreign')), findsOneWidget);
      expect(find.text('FOREIGN'), findsOneWidget);
      expect(
        find.text('Readings in 24 h 30', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('This radio has no polling claim.'), findsNothing);
    });
  });

  group('local mode', () {
    Json localTarget({bool signed = false}) => target(
      role: 'unassigned',
      state: '',
      latestReadingAt: now - 5 * minute,
      latestReadingRssi: -91,
      latestReadingSigned: signed,
    );
    Json local(List<Json> targets) => {
      'claim': null,
      'readings24h': 48,
      'foreignReadings24h': 48,
      'targets': targets,
    };

    testWidgets('no claim but repeaters: the note and the list', (
      tester,
    ) async {
      final opened = await pump(tester, local([localTarget()]));
      expect(
        find.text(
          'Local mode. This observer reports no claim, so slots and login '
          'state are not known.',
        ),
        findsOneWidget,
      );
      expect(find.text('LOCAL'), findsOneWidget);
      expect(find.text('FOREIGN'), findsNothing);
      // The count leads the section, with the Local tag on the same row.
      final count = find.byKey(const ValueKey('poller-local-readings'));
      expect(tester.widget<Text>(count).data, '48');
      expect(find.text('readings'), findsOneWidget);
      expect(
        (tester.getCenter(find.text('LOCAL')).dy - tester.getCenter(count).dy)
            .abs(),
        lessThan(8),
      );
      expect(find.text('This radio has no polling claim.'), findsNothing);
      // The note sits above the list.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('poller-local-note'))).dy,
        lessThan(tester.getTopLeft(find.text('Carp Ridge')).dy),
      );
      await tester.tap(find.text('Carp Ridge'));
      expect(opened, ['n-1']);
    });

    testWidgets('a card keeps the reading and drops what a claim tells', (
      tester,
    ) async {
      await pump(tester, local([localTarget(signed: true)]));
      expect(find.text('RSSI'), findsOneWidget);
      expect(find.text('-91'), findsOneWidget);
      expect(find.text('READING'), findsOneWidget);
      expect(find.text('5m ago'), findsOneWidget);
      expect(find.byKey(const ValueKey('reading-signed')), findsOneWidget);
      for (final gone in ['OWN', 'REQUESTED', 'NOT ASSIGNED']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expect(find.text('LAST REPLY'), findsNothing);
      expect(find.text('SNR'), findsNothing);
      expect(find.text('never'), findsNothing);
      expect(find.textContaining('evidence'), findsNothing);
      expect(find.byKey(const ValueKey('poller-meter')), findsNothing);
      expect(find.text('slots used'), findsNothing);
    });

    testWidgets('a card\'s origin tag comes from the reading', (tester) async {
      final tag = find.byKey(const ValueKey('origin-from-reading'));

      await pump(
        tester,
        local([
          {...localTarget(signed: true), 'latestReadingRequested': true},
        ]),
      );
      expect(find.text('REQUESTED'), findsOneWidget);
      expect(find.text('OWN'), findsNothing);
      expect(tag, findsOneWidget);
      expect(find.text('NOT ASSIGNED'), findsNothing);

      await pump(
        tester,
        local([
          {...localTarget(signed: true), 'latestReadingRequested': false},
        ]),
      );
      expect(find.text('OWN'), findsOneWidget);
      expect(find.text('REQUESTED'), findsNothing);
      expect(tag, findsOneWidget);

      // An older server leaves the key out.
      await pump(tester, local([localTarget(signed: true)]));
      expect(find.text('OWN'), findsNothing);
      expect(find.text('REQUESTED'), findsNothing);
      expect(tag, findsNothing);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await pump(
          tester,
          local([
            {...localTarget(signed: true), 'latestReadingRequested': true},
            localTarget(),
          ]),
          width: 320,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('polling key and access', () {
    const key =
        'ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34';

    testWidgets('no key, no block', (tester) async {
      await pump(tester, answer(targets: [target()]));
      expect(find.byKey(const ValueKey('poll-key')), findsNothing);
      expect(find.byKey(const ValueKey('target-access')), findsNothing);
    });

    testWidgets('the key shows under the slots with a copy button', (
      tester,
    ) async {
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
      await pump(tester, {...answer(), 'pollKey': key});
      expect(find.text('POLLING KEY'), findsOneWidget);
      expect(find.text(key), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-key-verified')), findsNothing);
      expect(
        find.textContaining('The key this poller logs in to repeaters with'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('poll-key-copy')));
      await tester.pump();
      expect(copied, [key]);
    });

    testWidgets('a proven key carries the Verified chip', (tester) async {
      await pump(tester, {
        ...answer(),
        'pollKey': key,
        'pollKeyVerified': true,
      });
      expect(find.text('VERIFIED'), findsOneWidget);
    });

    testWidgets('a malformed key is not shown', (tester) async {
      await pump(tester, {...answer(), 'pollKey': 42, 'pollKeyVerified': true});
      expect(find.byKey(const ValueKey('poll-key')), findsNothing);
    });

    testWidgets('a target says the access it was given', (tester) async {
      String shown(String publicKey) => tester
          .widget<RichText>(
            find.descendant(
              of: find.descendant(
                of: find.byKey(ValueKey('poller-target-$publicKey')),
                matching: find.byKey(const ValueKey('target-access')),
              ),
              matching: find.byType(RichText),
            ),
          )
          .text
          .toPlainText();
      await pump(
        tester,
        answer(
          targets: [
            {...target(publicKey: 'a1'), 'access': 'guest', 'keyMode': 'own'},
            {...target(publicKey: 'a2'), 'access': 'read_only'},
            {
              ...target(publicKey: 'a3'),
              'access': 'read_write',
              'keyMode': 'password',
            },
            {...target(publicKey: 'a4'), 'access': null},
            target(publicKey: 'a5'),
          ],
        ),
      );
      expect(shown('a1'), 'Access Guest');
      expect(shown('a2'), 'Access Read-only');
      expect(shown('a3'), 'Access Read/write · password');
      expect(shown('a4'), 'Access -');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('poller-target-a5')),
          matching: find.byKey(const ValueKey('target-access')),
        ),
        findsNothing,
      );
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('fits 320 pt at text scale $scale', (tester) async {
        await pump(
          tester,
          {
            ...answer(
              targets: [
                {...target(), 'access': 'read_write', 'keyMode': 'password'},
              ],
            ),
            'pollKey': key,
            'pollKeyVerified': true,
          },
          width: 320,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
