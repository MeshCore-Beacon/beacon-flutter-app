import 'package:beacon/features/directory/poll_access.dart';
import 'package:flutter_test/flutter_test.dart';

const key = 'ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34';

void main() {
  test('access is one of the three levels or nothing', () {
    expect(pollAccess({'access': 'guest'}), 'guest');
    expect(pollAccess({'access': 'read_only'}), 'read_only');
    expect(pollAccess({'access': 'read_write'}), 'read_write');
    expect(pollAccess({}), isNull);
    expect(pollAccess({'access': null}), isNull);
    expect(pollAccess({'access': 'admin'}), isNull);
    expect(pollAccess({'access': 1}), isNull);
  });

  test('the poll key is 64 lowercase hex or nothing', () {
    expect(pollKey({'pollKey': key}), key);
    expect(pollKey({}), isNull);
    expect(pollKey({'pollKey': null}), isNull);
    expect(pollKey({'pollKey': ''}), isNull);
    expect(pollKey({'pollKey': key.substring(1)}), isNull);
    expect(pollKey({'pollKey': '$key; reboot'}), isNull);
    expect(pollKey({'pollKey': 7}), isNull);
  });

  test('a key counts as verified only when the server says true', () {
    expect(verifiedPollKey({'pollKey': key, 'pollKeyVerified': true}), key);
    expect(verifiedPollKey({'pollKey': key}), isNull);
    expect(verifiedPollKey({'pollKey': key, 'pollKeyVerified': false}), isNull);
    expect(
      verifiedPollKey({'pollKey': key, 'pollKeyVerified': 'true'}),
      isNull,
    );
    expect(verifiedPollKey({'pollKeyVerified': true}), isNull);
  });

  test('grant ends in 1, undo in 0', () {
    expect(grantCommand(key), 'setperm $key 1');
    expect(revokeCommand(key), 'setperm $key 0');
  });

  test('the access label names the level and a password login', () {
    expect(accessLabel({'access': 'guest'}), 'Guest');
    expect(accessLabel({'access': 'read_only', 'keyMode': 'own'}), 'Read-only');
    expect(
      accessLabel({'access': 'read_write', 'keyMode': 'password'}),
      'Read/write · password',
    );
    expect(accessLabel({'access': null, 'keyMode': 'password'}), '-');
    expect(accessLabel({}), '-');
  });
}
