import 'dart:convert';

import 'package:beacon/core/account.dart';
import 'package:beacon/core/api.dart';
import 'package:beacon/core/auth_api.dart';
import 'package:beacon/core/strings.dart';
import 'package:beacon/core/theme.dart';
import 'package:beacon/core/token_store.dart';
import 'package:beacon/features/directory/directory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'folds.dart';

const base = 'https://test.invalid';
const notice =
    'The guest password is shared with volunteer observers so they can ask this repeater for its stats. Never enter an admin password.';

http.Response ok(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response fail(int status, String code) => ok({
  'error': {'code': code, 'message': 'raw'},
}, status);

Map<String, dynamic> existing(String status, {String? nodeId = 'node-1'}) => {
  'id': 'r1',
  'node': {'id': nodeId, 'publicKey': 'pk', 'name': 'Hill'},
  'status': status,
  'statusReason': '',
  'hasPassword': false,
  'createdAt': 1,
  'updatedAt': 1,
  'poller': null,
  'latestReadingAt': null,
};

Finder inner(Finder f) =>
    find.descendant(of: f, matching: find.byType(TextField));

/// The text of the info tip whose message contains [part].
String tipWith(WidgetTester tester, String part) => tester
    .widgetList<Tooltip>(find.byType(Tooltip))
    .map((t) => t.message ?? '')
    .firstWhere((m) => m.contains(part));

Future<void> settleDialog(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() async {
    await Future.wait([BeaconTheme.load(), loadStrings()]);
    language = 'en';
  });

  late List<Map<String, dynamic>> requests;
  late int limit;
  late http.Response Function(http.Request)? onPost;
  late List<http.Request> sent;
  late AccountState shown;

  Future<void> pump(
    WidgetTester tester, {
    bool signedIn = true,
    bool feature = true,
    String type = 'repeater',
    bool readings = false,
    AccountState? account,
    List<Map<String, dynamic>>? foreign,
    String? telemetryForeign,
    Map<String, dynamic>? poller,
    void Function(String, String)? onOpen,
    double width = 800,
  }) async {
    tester.view.physicalSize = Size(width, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tokens = MemoryTokenStore();
    await tokens.write(base, 'tok');
    final authApi = AuthApi(
      base,
      tokens,
      client: MockClient((r) async {
        sent.add(r);
        if (r.method == 'POST') {
          return onPost?.call(r) ?? ok({'id': 'new'}, 201);
        }
        if (r.url.path.endsWith('/me/telemetry-requests')) {
          return ok({'limit': limit, 'requests': requests});
        }
        return ok({});
      }),
    );
    final state = account ?? AccountState(authApi);
    shown = state;
    if (signedIn) state.adopt({'id': 'u1', 'username': 'ridge'});
    final api = ApiClient(
      Uri.parse(base),
      transientRetries: 0,
      client: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/info')) {
          return ok({
            'features': {
              'polling': true,
              'accounts': 'on',
              'telemetryRequests': feature,
            },
          });
        }
        if (path.endsWith('/telemetry')) {
          return ok({
            'polled': readings,
            'foreign': ?telemetryForeign,
            'points': readings
                ? [
                    {
                      't': DateTime.now().millisecondsSinceEpoch,
                      'batteryMv': 4000,
                    },
                  ]
                : [],
          });
        }
        if (path.endsWith('/polling')) {
          return ok({
            'polled': readings,
            'poller': poller,
            'standbys': [],
            'foreign': ?foreign,
          });
        }
        return ok(
          path.endsWith('/observations')
              ? {'items': [], 'hasMore': false}
              : path.endsWith('/neighbors')
              ? []
              : {'id': 'node-1', 'publicKey': 'pk', 'nodeTypeName': type},
        );
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: BeaconTheme.all.first.data,
        home: EntityDetailScreen(
          kind: 'node',
          id: 'node-1',
          api: api,
          account: state,
          region: const {},
          onOpen: onOpen ?? (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openFolds(tester);
  }

  setUp(() {
    requests = [];
    limit = 3;
    onPost = null;
    sent = [];
  });

  Finder field() => find.byKey(const ValueKey('request-password'));

  testWidgets(
    'a typed guest password does not carry over to the next account',
    (tester) async {
      await pump(tester);
      final account = shown;
      await tester.enterText(field(), 'A-secret');
      account.adopt(null);
      await tester.pumpAndSettle();
      account.adopt({'id': 'u2', 'username': 'valley'});
      await tester.pumpAndSettle();
      await openFolds(tester);
      expect(
        tester.widget<TextField>(inner(field())).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets('a repeater with no readings gets the block on its own', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('TELEMETRY'), findsNothing);
    expect(find.text('REQUEST TELEMETRY'), findsOneWidget);
    expect(find.text(notice), findsNothing);
    expect(
      tipWith(tester, notice),
      contains('volunteer observers that can hear'),
    );
    expect(find.text('Guest password only, never admin.'), findsOneWidget);
    expect(find.text('0 of 3 used'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Request telemetry'),
      findsOneWidget,
    );
  });

  testWidgets('with readings the block sits inside the Telemetry section', (
    tester,
  ) async {
    await pump(tester, readings: true);
    expect(find.text('TELEMETRY'), findsOneWidget);
    expect(find.text('REQUEST TELEMETRY'), findsNothing);
    expect(find.text('Request telemetry'), findsWidgets);
    expect(tipWith(tester, notice), isNotEmpty);
  });

  testWidgets('a room server also gets it', (tester) async {
    await pump(tester, type: 'room server');
    expect(tipWith(tester, notice), isNotEmpty);
  });

  testWidgets(
    'nothing for a companion, a signed-out user or a server without it',
    (tester) async {
      await pump(tester, type: 'companion');
      expect(find.text(notice), findsNothing);
      await pump(tester, signedIn: false);
      expect(find.text(notice), findsNothing);
      await pump(tester, feature: false);
      expect(find.text(notice), findsNothing);
      expect(
        sent.where((r) => r.url.path.contains('telemetry-requests')),
        isEmpty,
      );
    },
  );

  testWidgets('the guest password field is obscured, capped, not autofilled', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(field(), 'y' * 20);
    final input = tester.widget<TextField>(inner(field()));
    expect(input.controller!.text.length, 15);
    expect(input.obscureText, true);
    expect(input.autofillHints, isNull);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(tester.widget<TextField>(inner(field())).obscureText, false);
  });

  testWidgets('submitting sends the node and password, then clears the field', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(field(), 'guest1');
    onPost = (_) {
      requests = [existing('waiting')];
      return ok({'id': 'r1'}, 201);
    };
    await tester.tap(find.widgetWithText(FilledButton, 'Request telemetry'));
    await tester.pumpAndSettle();
    final post = sent.firstWhere((r) => r.method == 'POST');
    expect(jsonDecode(post.body), {'nodeId': 'node-1', 'password': 'guest1'});
    // Never in a URL.
    expect(sent.any((r) => r.url.toString().contains('guest1')), isFalse);
    expect(field(), findsNothing);
    expect(
      find.text('Waiting for an observer that can reach it'),
      findsOneWidget,
    );
    expect(find.text('Manage in profile'), findsOneWidget);
  });

  testWidgets('with no password only the node is sent', (tester) async {
    await pump(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Request telemetry'));
    await tester.pumpAndSettle();
    expect(jsonDecode(sent.firstWhere((r) => r.method == 'POST').body), {
      'nodeId': 'node-1',
    });
  });

  testWidgets('a refusal shows its reason and keeps the form', (tester) async {
    await pump(tester);
    onPost = (_) => fail(409, 'no_password_blocked');
    await tester.tap(find.widgetWithText(FilledButton, 'Request telemetry'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This repeater gives admin access without a password, so it cannot be polled this way',
      ),
      findsOneWidget,
    );
    expect(field(), findsOneWidget);
  });

  testWidgets('already requested shows its status and a profile button', (
    tester,
  ) async {
    requests = [existing('active')];
    await pump(tester);
    expect(find.text('Being polled'), findsOneWidget);
    expect(field(), findsNothing);
    expect(find.text(notice), findsNothing);
    await tester.tap(find.text('Manage in profile'));
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsWidgets);
  });

  testWidgets('the request block says what the poller reports', (tester) async {
    requests = [
      {
        ...existing('active'),
        'poller': {
          'observerId': 'o1',
          'name': 'HOWL',
          'state': 'not_direct',
          'stateAt': 1700000000000,
        },
      },
    ];
    await pump(tester);
    expect(
      find.text(
        'Assigned to HOWL, which cannot hear this repeater directly right now.',
      ),
      findsOneWidget,
    );
    expect(find.text('Being polled'), findsNothing);
  });

  group('a healthy request under a poll line that names its poller', () {
    final howl = {
      'observerId': 'o1',
      'name': 'HOWL',
      'state': 'ok',
      'stateAt': 1700000000000,
    };
    setUp(
      () => requests = [
        {...existing('active'), 'poller': howl},
      ],
    );

    testWidgets('does not name the poller twice', (tester) async {
      await pump(tester, readings: true, poller: howl);
      expect(find.text('Your request'), findsOneWidget);
      expect(find.text('Being polled by HOWL'), findsNothing);
      expect(find.text('Manage in profile'), findsOneWidget);
    });

    testWidgets('still names it when no poll line shows', (tester) async {
      await pump(tester);
      expect(find.text('Being polled by HOWL'), findsOneWidget);
      expect(find.text('Your request'), findsNothing);
    });
  });

  testWidgets('a request matches the repeater by key when its id is missing', (
    tester,
  ) async {
    requests = [existing('login_failed', nodeId: null)];
    await pump(tester);
    expect(find.text('The repeater refused the password'), findsOneWidget);
  });

  testWidgets('at the limit the button is off and says so', (tester) async {
    limit = 1;
    requests = [
      {
        ...existing('active'),
        'id': 'r9',
        'node': {'id': 'other', 'publicKey': 'zz', 'name': 'Elsewhere'},
      },
    ];
    await pump(tester);
    expect(find.text('1 of 1 used'), findsOneWidget);
    expect(find.textContaining('used all your requests'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Request telemetry'),
    );
    expect(button.onPressed, isNull);
  });

  group('foreign observers', () {
    const confirm = 'already being checked by an observer this site';
    final lakeside = {
      'observerId': 'obs-lake',
      'name': 'Lakeside',
      'pollHost': 'other.example.org',
      'signed': true,
      'claimed': true,
      'latestReadingAt': DateTime.now().millisecondsSinceEpoch,
    };
    List<Map<String, dynamic>> posts() => [
      for (final r in sent)
        if (r.method == 'POST') jsonDecode(r.body) as Map<String, dynamic>,
    ];

    testWidgets('a 409 foreign_poller asks, then resends with the flag', (
      tester,
    ) async {
      onPost = (r) => (jsonDecode(r.body) as Map)['acknowledgeForeign'] == true
          ? ok({'id': 'new'}, 201)
          : fail(409, 'foreign_poller');
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('request-submit')));
      // The button spins while the dialog is up, so it never settles.
      await settleDialog(tester);
      expect(find.textContaining(confirm), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-yes')));
      await tester.pumpAndSettle();
      expect(posts(), [
        {'nodeId': 'node-1'},
        {'nodeId': 'node-1', 'acknowledgeForeign': true},
      ]);
      expect(find.textContaining('this site doesn'), findsNothing);
    });

    testWidgets('cancel sends nothing more and shows no error', (tester) async {
      onPost = (_) => fail(409, 'foreign_poller');
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('request-submit')));
      await settleDialog(tester);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(posts(), [
        {'nodeId': 'node-1'},
      ]);
      expect(find.textContaining('turned this request down'), findsNothing);
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('request-submit')),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('a 409 this build does not know reads as a refusal', (
      tester,
    ) async {
      onPost = (_) => fail(409, 'something_new');
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('request-submit')));
      await tester.pumpAndSettle();
      expect(
        find.text('The server turned this request down. Reload and try again.'),
        findsOneWidget,
      );
    });

    testWidgets('a known foreign observer is asked about before sending', (
      tester,
    ) async {
      await pump(tester, readings: true, foreign: [lakeside]);
      await tester.ensureVisible(find.byKey(const ValueKey('request-submit')));
      await tester.tap(find.byKey(const ValueKey('request-submit')));
      // The button spins while the dialog is up, so it never settles.
      await settleDialog(tester);
      expect(find.textContaining(confirm), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-yes')));
      await tester.pumpAndSettle();
      expect(posts(), [
        {'nodeId': 'node-1', 'acknowledgeForeign': true},
      ]);
    });

    testWidgets('they are listed under Reported by with a Foreign tag', (
      tester,
    ) async {
      final opened = <String>[];
      await pump(
        tester,
        readings: true,
        foreign: [lakeside],
        onOpen: (kind, id) => opened.add('$kind:$id'),
      );
      // No poller of this server checks it, so they are not "also".
      expect(find.text('Reported by'), findsOneWidget);
      expect(find.text('Also reported by'), findsNothing);
      expect(find.text('Lakeside'), findsOneWidget);
      expect(find.textContaining('other.example.org'), findsOneWidget);
      expect(find.text('FOREIGN'), findsOneWidget);
      // No poller here, so nothing says it is checked twice.
      expect(find.byKey(const ValueKey('also-checked')), findsNothing);
      await tester.tap(find.text('FOREIGN'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining("an observer this site doesn't"),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 13));
      await tester.tap(find.text('Lakeside'));
      expect(opened, ['observerPoller:obs-lake']);
    });

    for (final width in [800.0, 320.0]) {
      testWidgets('entries show Signed and a readings-only note ($width)', (
        tester,
      ) async {
        await pump(
          tester,
          readings: true,
          width: width,
          foreign: [
            {...lakeside, 'name': 'Lakeside_Ridge_Observer_Long_Name'},
            {
              'observerId': 'obs-local',
              'name': 'Local One',
              'pollHost': null,
              'signed': false,
              'claimed': false,
              'local': true,
              'latestReadingAt': null,
            },
          ],
        );
        expect(tester.takeException(), isNull);
        expect(find.text('SIGNED'), findsOneWidget);
        expect(find.text('FOREIGN'), findsOneWidget);
        expect(find.text('LOCAL'), findsOneWidget);
        expect(find.text('sends readings only'), findsOneWidget);
        // The signed, claimed entry gets no note.
        expect(find.textContaining('other.example.org'), findsOneWidget);
        expect(
          find.textContaining('sends readings only · other'),
          findsNothing,
        );
        await tester.tap(find.text('SIGNED'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('checked the signature'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 13));
      });
    }

    testWidgets(
      'an unclaimed reporter is tagged Local, a claimed one Foreign',
      (tester) async {
        await pump(
          tester,
          readings: true,
          foreign: [
            lakeside,
            {
              ...lakeside,
              'observerId': 'obs-local',
              'claimed': false,
              'local': true,
            },
            // An older server sends no claimed: it stays Foreign.
            {...lakeside, 'observerId': 'obs-old'}..remove('claimed'),
          ],
        );
        expect(
          find.byKey(const ValueKey('local-tag-obs-local')),
          findsOneWidget,
        );
        expect(find.text('LOCAL'), findsOneWidget);
        expect(find.text('FOREIGN'), findsNWidgets(2));
        await tester.tap(find.text('LOCAL'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.text(
            'Polled by an observer in local mode, set up by its owner. This '
            'server does not manage it.',
          ),
          findsOneWidget,
        );
        await tester.pumpAndSettle(const Duration(seconds: 13));
      },
    );

    testWidgets('the section tag says Local when every reporter is unclaimed', (
      tester,
    ) async {
      final local = {
        ...lakeside,
        'observerId': 'obs-local',
        'claimed': false,
        'local': true,
      };
      await pump(
        tester,
        readings: true,
        telemetryForeign: 'all',
        foreign: [local],
      );
      expect(find.text('LOCAL SOURCE'), findsOneWidget);
      expect(find.text('FOREIGN SOURCE'), findsNothing);
      await tester.tap(find.text('LOCAL SOURCE'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
          'Polled by an observer in local mode, set up by its owner. This '
          'server does not manage it.',
        ),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 13));

      await pump(
        tester,
        readings: true,
        telemetryForeign: 'some',
        foreign: [local],
      );
      expect(find.text('INCLUDES LOCAL READINGS'), findsOneWidget);
      expect(find.text('INCLUDES FOREIGN READINGS'), findsNothing);

      // One claimed reporter keeps the foreign wording.
      await pump(
        tester,
        readings: true,
        telemetryForeign: 'all',
        foreign: [local, lakeside],
      );
      expect(find.text('FOREIGN SOURCE'), findsOneWidget);
      expect(find.text('LOCAL SOURCE'), findsNothing);

      // An older server sends no claimed: foreign.
      await pump(
        tester,
        readings: true,
        telemetryForeign: 'some',
        foreign: [
          {...lakeside}..remove('claimed'),
        ],
      );
      expect(find.text('INCLUDES FOREIGN READINGS'), findsOneWidget);
      expect(find.text('INCLUDES LOCAL READINGS'), findsNothing);
    });

    testWidgets('a poller and a foreign observer say it is checked twice', (
      tester,
    ) async {
      await pump(
        tester,
        readings: true,
        foreign: [lakeside],
        poller: {'observerId': 'obs-own', 'name': 'Ridge'},
      );
      expect(find.text('Also checked by an outside observer'), findsOneWidget);
    });

    testWidgets('the telemetry section is tagged by its foreign share', (
      tester,
    ) async {
      await pump(tester, readings: true, telemetryForeign: 'all');
      expect(find.text('FOREIGN SOURCE'), findsOneWidget);
      await pump(tester, readings: true, telemetryForeign: 'some');
      expect(find.text('INCLUDES FOREIGN READINGS'), findsOneWidget);
      await pump(tester, readings: true, telemetryForeign: 'none');
      expect(find.text('FOREIGN SOURCE'), findsNothing);
      expect(find.text('INCLUDES FOREIGN READINGS'), findsNothing);
    });

    testWidgets('a 2.3.0 server without the fields shows nothing new', (
      tester,
    ) async {
      await pump(
        tester,
        readings: true,
        poller: {'observerId': 'obs-own', 'name': 'Ridge'},
      );
      expect(find.text('Also reported by'), findsNothing);
      expect(find.text('FOREIGN'), findsNothing);
      expect(find.text('FOREIGN SOURCE'), findsNothing);
      expect(find.byKey(const ValueKey('also-checked')), findsNothing);
    });
  });
}
