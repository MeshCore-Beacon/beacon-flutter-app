import 'dart:async';
import 'dart:convert';

import 'package:beacon/core/api.dart';
import 'package:beacon/core/filter_sheet.dart';
import 'package:beacon/features/directory/directory.dart';
import 'package:beacon/features/directory/node_chips.dart';
import 'package:beacon/features/map/map_markers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final kind in ['nodes']) {
    testWidgets('$kind uses name order when activity counts are tied', (
      tester,
    ) async {
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          return http.Response(
            jsonEncode(
              r.url.path.endsWith('/$kind')
                  ? {
                      'items': [
                        {'id': 'z', 'name': 'Zulu', 'lastSeen': 9000},
                        {'id': 'a', 'name': 'alpha', 'lastSeen': 1000},
                        {
                          'id': 'b',
                          if (kind == 'observers')
                            'displayName': 'Bravo'
                          else
                            'name': 'Bravo',
                          'lastSeen': 5000,
                        },
                      ],
                      'hasMore': false,
                    }
                  : [],
            ),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DirectoryScreen(
              kind: kind,
              api: api,
              region: const {},
              onOpen: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('alpha')).dy,
        lessThan(tester.getTopLeft(find.text('Bravo')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Bravo')).dy,
        lessThan(tester.getTopLeft(find.text('Zulu')).dy),
      );
    });
  }

  testWidgets('observers default to most traffic and allow name sorting', (
    tester,
  ) async {
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        if (!r.url.path.endsWith('/directory')) return http.Response('[]', 200);
        final entries = [
          {
            'id': 'z',
            'displayName': 'Zulu',
            'status': 'online',
            'observationCount': 100,
          },
          {
            'id': 'a',
            'displayName': 'Alpha',
            'status': 'online',
            'observationCount': 25,
          },
          {
            'id': 'b',
            'displayName': 'Bravo',
            'status': 'offline',
            'observationCount': 0,
          },
        ];
        if (r.url.queryParameters['sort'] == 'name') {
          entries.sort(
            (a, b) => '${a['displayName']}'.compareTo('${b['displayName']}'),
          );
        }
        return http.Response(
          jsonEncode({
            'items': entries,
            'windowStart': 1767225600000,
            'windowEnd': 1767830400000,
            'effectiveSort': 'traffic',
            'hasMore': false,
            'coverage': {'status': 'complete'},
            'maxObservationCount': 100,
            'observerTypes': [],
          }),
          200,
        );
      }),
    );
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'observers',
            api: api,
            region: const {},
            onOpen: (kind, id) => opened = '$kind/$id',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Zulu')).dy,
      lessThan(tester.getTopLeft(find.text('Alpha')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Alpha')).dy,
      lessThan(tester.getTopLeft(find.text('Bravo')).dy),
    );
    expect(find.text('100'), findsOneWidget);
    await tester.tap(find.text('Zulu'));
    expect(opened, 'observer/z');
    await tester.tap(find.byTooltip('Sort observers'));
    await tester.pumpAndSettle();
    expect(find.text('Most traffic'), findsOneWidget);
    await tester.tap(find.text('Name').last);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Alpha')).dy,
      lessThan(tester.getTopLeft(find.text('Zulu')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'observer status updates preserve snapshot rows and scroll position',
    (tester) async {
      final events = StreamController<Map<String, dynamic>>.broadcast();
      final update = Completer<http.Response>();
      var calls = 0;
      Map<String, dynamic> observer(int i, {String status = 'online'}) => {
        'id': '$i',
        'name': 'Observer ${i.toString().padLeft(2, '0')}',
        'status': status,
      };
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          if (!r.url.path.endsWith('/directory')) {
            return http.Response('[]', 200);
          }
          calls++;
          if (calls > 1) return update.future;
          return http.Response(
            jsonEncode({
              'items': List.generate(30, (i) => observer(i)),
              'hasMore': false,
              'windowStart': 1767225600000,
              'windowEnd': 1767830400000,
              'effectiveSort': 'traffic',
              'coverage': {'status': 'complete'},
              'maxObservationCount': 0,
            }),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DirectoryScreen(
              kind: 'observers',
              api: api,
              region: const {},
              events: events.stream,
              onOpen: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(350);
      await tester.pumpAndSettle();
      final row = find.text('Observer 08');
      final position = tester.getTopLeft(row);
      final offset = scroll.position.pixels;
      events.add({
        'event': 'observerStatus',
        'data': {'observerId': '8', 'online': false},
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 801));
      expect(calls, 1);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.getTopLeft(row), position);
      update.complete(
        http.Response(
          jsonEncode({
            'items': List.generate(
              30,
              (i) => observer(29 - i, status: 'offline'),
            ),
            'hasMore': false,
            'windowStart': 1767225600000,
            'windowEnd': 1767830400000,
            'effectiveSort': 'traffic',
            'coverage': {'status': 'complete'},
            'maxObservationCount': 0,
          }),
          200,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row), position);
      expect(scroll.position.pixels, offset);
      expect(find.byTooltip('Offline'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await events.close();
    },
  );

  testWidgets(
    'channel pins scope filter and prepends older pages without moving the reader',
    (tester) async {
      final older = Completer<http.Response>();
      var olderCalls = 0;
      Map<String, dynamic> message(int id) => {
        'id': id,
        'sentAt': id * 1000,
        'senderName': 'Alice',
        'content': 'Message $id',
        'packetHash': 'packet$id',
      };
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/scopes')) {
            return http.Response('["#at"]', 200);
          }
          if (!r.url.path.endsWith('/messages')) {
            return http.Response('{"id":1,"name":"Public"}', 200);
          }
          if (r.url.queryParameters.containsKey('cursor')) {
            olderCalls++;
            return older.future;
          }
          return http.Response(
            jsonEncode({
              'items': List.generate(50, (i) => message(i + 51)),
              'hasMore': true,
              'nextCursor': 51,
            }),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EntityDetailScreen(
            kind: 'channel',
            id: '1',
            api: api,
            region: const {},
            onOpen: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final filter = find.byType(DropdownButtonFormField<String>);
      final filterPosition = tester.getTopLeft(filter);
      final list = tester.widget<ListView>(
        find.byKey(const ValueKey('channel-message-list')),
      );
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent - 100);
      await tester.pump();
      expect(olderCalls, 1);
      expect(tester.getTopLeft(filter), filterPosition);
      final anchor = find.text('Message 55');
      final anchorPosition = tester.getTopLeft(anchor);
      older.complete(
        http.Response(
          jsonEncode({
            'items': List.generate(50, (i) => message(i + 1)),
            'hasMore': false,
          }),
          200,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(anchor).dy, closeTo(anchorPosition.dy, 1));
      expect(tester.getTopLeft(filter), filterPosition);
      expect(find.text('Load older'), findsNothing);
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(olderCalls, 1);
      expect(find.text('Message 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nodes filter transmits canonical lowercase type name', (
    tester,
  ) async {
    final requests = <Uri>[];
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        requests.add(r.url);
        return http.Response(
          jsonEncode(
            r.url.path.endsWith('/scopes')
                ? []
                : {'items': [], 'hasMore': false},
          ),
          200,
        );
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'nodes',
            api: api,
            region: const {},
            onOpen: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Any').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repeater').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(requests.last.queryParameters['typeName'], 'repeater');
  });
  testWidgets('nodes scope filter goes to the server', (tester) async {
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final requests = <Uri>[];
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        requests.add(r.url);
        if (r.url.path.endsWith('/scopes')) {
          return http.Response('["#bc"]', 200);
        }
        final scoped = r.url.queryParameters['scope'] == '#bc';
        return http.Response(
          jsonEncode({
            // List rows carry no defaultScope.
            'items': [
              {'id': 'a', 'name': 'Scoped node'},
              if (!scoped) {'id': 'b', 'name': 'Other node'},
            ],
            'hasMore': false,
          }),
          200,
        );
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
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    final scope = find.byKey(const ValueKey('scope:null'));
    expect(find.byType(FilterField<String>), findsWidgets);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.byType(MenuAnchor), findsNothing);
    await tester.ensureVisible(scope);
    await tester.tap(scope);
    await tester.pumpAndSettle();
    await tester.tap(find.text('#bc').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(requests.last.queryParameters['scope'], '#bc');
    expect(find.text('Scoped node'), findsOneWidget);
    expect(find.text('Other node'), findsNothing);

    // A listed node that moves to another scope can leave the list.
    final before = requests.length;
    events.add({
      'type': 'event',
      'event': 'nodeUpdate',
      'data': {'nodeId': 'a', 'defaultScope': '#other'},
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(requests.skip(before).single.queryParameters['scope'], '#bc');
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  testWidgets('empty region issues no unbounded directory request', (
    tester,
  ) async {
    final requests = <Uri>[];
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        requests.add(r.url);
        return http.Response('[]', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'nodes',
            api: api,
            region: const {'iatas': ''},
            onOpen: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(find.text('No nodes found'), findsOneWidget);
  });
  testWidgets(
    'channel message preserves zero signal content and packet navigation',
    (tester) async {
      String? selected;
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          final path = r.url.path;
          return http.Response(
            jsonEncode(
              path.endsWith('/scopes')
                  ? []
                  : path.endsWith('/messages')
                  ? {
                      'items': [
                        {
                          'id': 1,
                          'senderName': 'Alice',
                          'content': 'Mesh message',
                          'packetHash': 'abc',
                          'sentAt': 1000,
                          'observationCount': 2,
                        },
                      ],
                      'hasMore': false,
                    }
                  : {'id': 4, 'name': 'Public', 'keyKnown': true},
            ),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EntityDetailScreen(
            kind: 'channel',
            id: '4',
            api: api,
            region: const {},
            onOpen: (k, id) => selected = '$k/$id',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mesh message'), findsOneWidget);
      await tester.tap(find.text('2 observations'));
      expect(selected, 'packet/abc');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('routes request every selected IATA in one call', (tester) async {
    final requested = <Map<String, String>>[];
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        if (r.url.path.endsWith('/routes')) {
          requested.add(r.url.queryParameters);
        }
        return http.Response('[]', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'routes',
            api: api,
            region: const {'iatas': 'YVR,YYJ'},
            onOpen: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requested, [
      {'iatas': 'YVR,YYJ', 'limit': '50'},
    ]);
  });
  testWidgets('old instance response cannot replace new directory', (
    tester,
  ) async {
    final delayed = Completer<http.Response>();
    final oldApi = ApiClient(
      Uri.parse('https://old.invalid'),
      client: MockClient(
        (r) async => r.url.path.endsWith('/nodes')
            ? delayed.future
            : http.Response('[]', 200),
      ),
    );
    final newApi = ApiClient(
      Uri.parse('https://new.invalid'),
      client: MockClient(
        (r) async => http.Response(
          r.url.path.endsWith('/nodes')
              ? ' {"items":[{"id":"new","name":"New instance node"}],"hasMore":false}'
              : '[]',
          200,
        ),
      ),
    );
    Widget screen(ApiClient api) => MaterialApp(
      home: Scaffold(
        body: DirectoryScreen(
          kind: 'nodes',
          api: api,
          region: const {},
          onOpen: (_, _) {},
        ),
      ),
    );
    await tester.pumpWidget(screen(oldApi));
    await tester.pump();
    await tester.pumpWidget(screen(newApi));
    await tester.pumpAndSettle();
    delayed.complete(
      http.Response(
        '{"items":[{"id":"old","name":"Old instance node"}],"hasMore":false}',
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('New instance node'), findsOneWidget);
    expect(find.text('Old instance node'), findsNothing);
  });

  testWidgets('trace cards show only reached hops, including zero dB', (
    tester,
  ) async {
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        if (!r.url.path.endsWith('/traces')) return http.Response('[]', 200);
        return http.Response(
          jsonEncode([
            {
              'traceTag': '3f2a11c0',
              'traceType': 'TRACE',
              'pathHashes': ['a1', 'b2', 'c3'],
              'snrValues': [0, -2],
            },
            {
              'traceTag': '2311cc00',
              'traceType': 'PING',
              'pathHashes': ['d4'],
              'snrValues': [],
            },
          ]),
          200,
        );
      }),
    );
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'traces',
            api: api,
            region: const {},
            onOpen: (kind, id) => opened = '$kind/$id',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('0 dB'), findsOneWidget);
    expect(find.text('B2'), findsOneWidget);
    expect(find.text('C3'), findsNothing);
    expect(find.text('2311CC00'), findsOneWidget);
    expect(find.text('D4'), findsNothing);
    await tester.tap(find.text('3F2A11C0'));
    expect(opened, 'trace/3f2a11c0');
  });

  testWidgets('trace detail reloads when socket reconnect emits refresh', (
    tester,
  ) async {
    var requests = 0;
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        requests++;
        return http.Response('{"traceTag":"ABCD","packets":[]}', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EntityDetailScreen(
          kind: 'trace',
          id: 'ABCD',
          api: api,
          region: const {},
          events: events.stream,
          onOpen: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, 1);
    events.add({'type': 'refresh'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(requests, 2);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  testWidgets('node mobile card is compact and truncates long names', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient(
        (r) async => http.Response(
          r.url.path.endsWith('/nodes')
              ? jsonEncode({
                  'items': [
                    {
                      'id': 'one',
                      'name': 'A very long repeater name that should remain on one line',
                      'nodeTypeName': 'repeater',
                      'lat': 48.64,
                      'lng': -123.4,
                      'radio': '915,250,11',
                      'knownNeighborCount': 9,
                      'iatas': [
                        {'iata': 'YVR', 'lastHeard': 1},
                      ],
                    },
                    {
                      'id': 'two',
                      'name': 'Second repeater',
                      'nodeTypeName': 'repeater',
                      'iatas': [],
                    },
                  ],
                  'hasMore': false,
                })
              : '[]',
          200,
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'nodes',
            api: api,
            region: const {},
            onOpen: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final first = tester.getTopLeft(
      find.text('A very long repeater name that should remain on one line'),
    );
    final second = tester.getTopLeft(find.text('Second repeater'));
    expect(second.dy - first.dy, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'channel keeps an older future-dated message before newer receipts',
    (tester) async {
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient(
          (r) async => http.Response(
            jsonEncode(
              r.url.path.endsWith('/messages')
                  ? {
                      'items': [
                        {
                          'id': 2,
                          'senderName': 'New sender',
                          'content': 'New message',
                          'packetHash': 'new',
                          'sentAt': 2000,
                        },
                        {
                          'id': 1,
                          'senderName': 'Old sender',
                          'content': 'Old message',
                          'packetHash': 'old',
                          'sentAt': 9999999999999,
                        },
                      ],
                      'hasMore': false,
                    }
                  : r.url.path.endsWith('/scopes')
                  ? []
                  : {'id': 1, 'name': 'Public'},
            ),
            200,
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EntityDetailScreen(
            kind: 'channel',
            id: '1',
            api: api,
            region: const {},
            onOpen: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Old message')).dy,
        lessThan(tester.getTopLeft(find.text('New message')).dy),
      );
    },
  );

  testWidgets('legacy empty region slug never issues all-region routes', (
    tester,
  ) async {
    final calls = <Uri>[];
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        calls.add(r.url);
        return http.Response('[]', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectoryScreen(
            kind: 'routes',
            api: api,
            region: const {'region': 'empty'},
            onOpen: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });
  testWidgets(
    'legacy empty region prevents channel history and scope requests',
    (tester) async {
      final calls = <Uri>[];
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          calls.add(r.url);
          return http.Response('{"id":1,"name":"Public"}', 200);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EntityDetailScreen(
            kind: 'channel',
            id: '1',
            api: api,
            region: const {'region': 'empty'},
            onOpen: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls.map((e) => e.path), ['/api/v1/channels/1']);
    },
  );

  testWidgets('channel queues new-message refresh during older history fetch', (
    tester,
  ) async {
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final older = Completer<http.Response>();
    var firstPageCalls = 0;
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
        if (!r.url.path.endsWith('/messages')) {
          return http.Response('{"id":1,"name":"Public"}', 200);
        }
        if (r.url.queryParameters.containsKey('cursor')) return older.future;
        firstPageCalls++;
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': firstPageCalls == 1 ? 2 : 3,
                'sentAt': firstPageCalls == 1 ? 2000 : 3000,
                'senderName': 'Alice',
                'content': firstPageCalls == 1 ? 'Existing' : 'Latest',
                'packetHash': 'abc',
              },
            ],
            'hasMore': true,
            'nextCursor': 2,
          }),
          200,
        );
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EntityDetailScreen(
          kind: 'channel',
          id: '1',
          api: api,
          region: const {},
          events: events.stream,
          onOpen: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('channel-message-list')),
      const Offset(0, 350),
    );
    await tester.pump();
    events.add({
      'type': 'event',
      'event': 'channelMessage',
      'data': {'channelId': 1},
    });
    await tester.pump();
    older.complete(
      http.Response(
        '{"items":[{"id":1,"sentAt":1000,"senderName":"Alice","content":"Older"}],"hasMore":false}',
        200,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(firstPageCalls, 2);
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Older'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  testWidgets('directory queues refresh received during initial snapshot', (
    tester,
  ) async {
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final first = Completer<http.Response>();
    var calls = 0;
    final api = ApiClient(
      Uri.parse('https://test.invalid'),
      client: MockClient((r) async {
        if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
        calls++;
        return calls == 1
            ? first.future
            : http.Response(
                '{"items":[{"id":"new","name":"Latest node"}],"hasMore":false}',
                200,
              );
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
    await tester.pump();
    events.add({'type': 'refresh'});
    await tester.pump();
    first.complete(http.Response('{"items":[],"hasMore":false}', 200));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Latest node'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });

  testWidgets(
    'channels default to name order with Public pinned and others opt in',
    (tester) async {
      final filters = <String?>[];
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
          filters.add(r.url.queryParameters['keyKnown']);
          return http.Response(
            jsonEncode({
              'items': r.url.queryParameters['keyKnown'] == 'false'
                  ? [
                      {'id': 3, 'channelHash': 'dd', 'keyKnown': false},
                    ]
                  : [
                      {
                        'id': 1,
                        'name': 'Music',
                        'keyKnown': true,
                        'lastSeen': 3000,
                      },
                      {
                        'id': 2,
                        'name': 'Public',
                        'keyKnown': true,
                        'lastSeen': 1000,
                      },
                      {
                        'id': 4,
                        'name': 'alpha',
                        'keyKnown': true,
                        'lastSeen': 100,
                      },
                    ],
              'hasMore': false,
            }),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DirectoryScreen(
              kind: 'channels',
              api: api,
              region: const {},
              onOpen: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(filters, ['true']);
      expect(
        tester.getTopLeft(find.text('Public')).dy,
        lessThan(tester.getTopLeft(find.text('#Music')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Public')).dy,
        lessThan(tester.getTopLeft(find.text('#alpha')).dy),
      );
      expect(
        tester.getTopLeft(find.text('#alpha')).dy,
        lessThan(tester.getTopLeft(find.text('#Music')).dy),
      );
      await tester.tap(find.byTooltip('Sort loaded rows'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Public')).dy,
        lessThan(tester.getTopLeft(find.text('#alpha')).dy),
      );
      await tester.tap(find.text('Load other channels'));
      await tester.pumpAndSettle();
      expect(filters.contains('false'), isTrue);
      expect(find.text('dd'), findsOneWidget);
      expect(find.text('Public'), findsOneWidget);
    },
  );
  testWidgets(
    'poller rows show the poller icon and the filter goes to the server',
    (tester) async {
      final events = StreamController<Map<String, dynamic>>.broadcast();
      final requests = <Uri>[];
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          requests.add(r.url);
          if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'p',
                  'name': 'Polled',
                  'isObserver': true,
                  'isPoller': true,
                },
                {'id': 'o', 'name': 'Watcher', 'isObserver': true},
                {'id': 'n', 'name': 'Plain'},
              ],
              'hasMore': false,
            }),
            200,
          );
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
      expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-observer')), findsNWidgets(2));

      // A live update that flips a loaded node adds the icon without a reload.
      final before = requests.length;
      events.add({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'n', 'isPoller': true},
      });
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('chip-poller')), findsNWidgets(2));
      expect(requests.length, before);

      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      final poller = find.byKey(const ValueKey('poller:null'));
      await tester.ensureVisible(poller);
      await tester.tap(poller);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(requests.last.queryParameters['poller'], 'true');

      // With the filter on, a row that stops polling can leave the list.
      final reloads = requests.length;
      events.add({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'p', 'isPoller': false},
      });
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(requests.skip(reloads).single.queryParameters['poller'], 'true');
      await tester.pumpWidget(const SizedBox());
      await events.close();
    },
  );
  testWidgets(
    'pollers filter hides rows an old server returns and follows live flips',
    (tester) async {
      final events = StreamController<Map<String, dynamic>>.broadcast();
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
          // Ignores the poller param, like a server without it.
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'p', 'name': 'Polled', 'isPoller': true},
                {'id': 'n', 'name': 'Plain'},
              ],
              'hasMore': false,
            }),
            200,
          );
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
      expect(find.text('Plain'), findsOneWidget);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      final poller = find.byKey(const ValueKey('poller:null'));
      await tester.ensureVisible(poller);
      await tester.tap(poller);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.text('Polled'), findsOneWidget);
      expect(find.text('Plain'), findsNothing);

      events.add({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'p', 'isPoller': false},
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('Polled'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await events.close();
    },
  );
  testWidgets(
    'poller filter offers Any, Yes and No and a No list follows live flips',
    (tester) async {
      final events = StreamController<Map<String, dynamic>>.broadcast();
      final requests = <Uri>[];
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          requests.add(r.url);
          if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
          // Ignores the poller param, like a server without it.
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'p', 'name': 'Polled', 'isPoller': true},
                {'id': 'n', 'name': 'Plain'},
              ],
              'hasMore': false,
            }),
            200,
          );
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
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      final poller = find.byKey(const ValueKey('poller:null'));
      await tester.ensureVisible(poller);
      expect(
        find.descendant(of: poller, matching: find.text('Poller')),
        findsOneWidget,
      );
      await tester.tap(poller);
      await tester.pumpAndSettle();
      expect(find.text('Any'), findsWidgets);
      expect(find.text('Yes'), findsWidgets);
      expect(find.text('No'), findsWidgets);
      await tester.tap(find.text('No').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(requests.last.queryParameters['poller'], 'false');
      expect(find.text('Plain'), findsOneWidget);
      expect(find.text('Polled'), findsNothing);

      events.add({
        'type': 'event',
        'event': 'nodeUpdate',
        'data': {'nodeId': 'n', 'isPoller': true},
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('Plain'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await events.close();
    },
  );
  testWidgets(
    'list rows draw type chips in marker colours and role glyph chips',
    (tester) async {
      final api = ApiClient(
        Uri.parse('https://test.invalid'),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/scopes')) return http.Response('[]', 200);
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'a', 'name': 'Aa', 'nodeTypeName': 'companion'},
                {
                  'id': 'b',
                  'name': 'Bb',
                  'nodeTypeName': 'repeater',
                  'isPoller': true,
                  'isObserver': true,
                },
                {'id': 'c', 'name': 'Cc', 'nodeTypeName': 'room_server'},
                {
                  'id': 'd',
                  'name': 'Dd',
                  'nodeTypeName': 'sensor',
                  'isObserver': true,
                  'possiblyForeign': true,
                },
                {'id': 'e', 'name': 'Ee', 'nodeTypeName': 'gateway'},
              ],
              'hasMore': false,
            }),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DirectoryScreen(
              kind: 'nodes',
              api: api,
              region: const {},
              onOpen: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Color colorOf(String type) => tester
          .widget<NodeChip>(find.byKey(ValueKey('chip-type-$type')))
          .color;
      for (final type in nodeColors.keys) {
        expect(colorOf(type), nodeTypeColor(type), reason: type);
      }
      // Unknown type is grey, not one of the marker colours.
      final grey = colorOf('gateway');
      expect(nodeColors.keys.map(nodeTypeColor), isNot(contains(grey)));
      // One poller row (poller then observer glyph), one observer-only row.
      expect(find.byKey(const ValueKey('chip-poller')), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-observer')), findsNWidgets(2));
      final row = find.ancestor(
        of: find.byKey(const ValueKey('chip-poller')),
        matching: find.byType(Row),
      );
      final poller = tester.getTopLeft(
        find.byKey(const ValueKey('chip-poller')),
      );
      final observer = tester.getTopLeft(
        find.descendant(
          of: row.first,
          matching: find.byKey(const ValueKey('chip-observer')),
        ),
      );
      // Type, then observer, then poller, as everywhere.
      expect(observer.dx, lessThan(poller.dx));
      expect(
        find.byKey(const ValueKey('chip-caution-Possibly foreign')),
        findsOneWidget,
      );
    },
  );
}
