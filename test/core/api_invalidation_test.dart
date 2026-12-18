import 'dart:async';

import 'package:beacon/core/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'packet events expire exact paths and children across queries',
    () async {
      final api = ApiClient(
        Uri.parse('https://host/beacon-dev/'),
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(api.close);
      const params = {'iatas': 'A,B', 'limit': 10};
      for (final path in [
        '/packets/ab',
        '/packets/ab/path',
        '/packets/abc',
        '/packets',
      ]) {
        await api.getCached(path, params);
      }
      await api.getCached('packets/ab');
      api.handleLiveEvent({
        'event': 'packetObservation',
        'data': {'packetHash': 'ab'},
      });
      expect(api.peekCache('/packets/ab'), isNull);
      expect(api.peekCache('/packets/ab', params), isNull);
      expect(api.peekCache('/packets/ab/path', params), isNull);
      expect(api.peekCache('/packets/abc', params), isNotNull);
      expect(api.peekCache('/packets', params), isNotNull);
      api.invalidateCache();
      expect(api.peekCache('/packets/abc', params), isNull);
    },
  );

  test('late detail responses cannot restore an invalidated packet', () async {
    final old = Completer<http.Response>();
    var calls = 0;
    final api = ApiClient(
      Uri.parse('https://host'),
      client: MockClient((_) async {
        if (++calls == 1) return old.future;
        return http.Response('{"fresh":true}', 200);
      }),
    );
    addTearDown(api.close);
    final first = api.getCached('/packets/a/path');
    await Future<void>.delayed(Duration.zero);
    api.handleLiveEvent({
      'event': 'packetObservation',
      'data': {'packetHash': 'a'},
    });
    final second = api.getCached('/packets/a/path');
    old.complete(http.Response('{"fresh":false}', 200));
    expect((await first)['fresh'], isFalse);
    expect((await second)['fresh'], isTrue);
    expect(api.peekCache('/packets/a/path')['fresh'], isTrue);
    expect(calls, 2);
  });
}
