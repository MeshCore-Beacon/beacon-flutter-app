import 'package:beacon/features/account/alert_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('gone quiet and telemetry stopped take the same five hours', () {
    for (final kind in ['gone_quiet', 'telemetry_stopped']) {
      final spec = alertKinds.firstWhere((s) => s.kind == kind);
      expect(spec.input, AlertInput.hours);
      expect(spec.options, [3, 6, 12, 24, 48]);
    }
    expect(defaultThreshold['telemetry_stopped'], 12);
    expect(defaultThreshold['gone_quiet'], 24);
  });

  test('telemetry stopped sits right after back online', () {
    final order = [for (final s in alertKinds) s.kind];
    expect(order.sublist(0, 3), [
      'gone_quiet',
      'back_online',
      'telemetry_stopped',
    ]);
  });

  test('temperature limits are typed in the instance unit', () {
    expect(parseTenths('95', 'f'), 350);
    expect(parseTenths('14', 'f'), -100);
    expect(tenthsText(350, 'f'), '95');
    expect(tenthsText(-100, 'c'), '-10.0');
    expect(parseTenths('-10.0'), -100);
  });

  test('whole Fahrenheit survives the round trip', () {
    for (var f = -58; f <= 302; f++) {
      expect(tenthsText(parseTenths('$f', 'f'), 'f'), '$f');
    }
  });

  test('the Fahrenheit limits are the Celsius range', () {
    expect(tenthsInRange(parseTenths('-58', 'f')!), isTrue);
    expect(tenthsInRange(parseTenths('302', 'f')!), isTrue);
    expect(tenthsInRange(parseTenths('-59', 'f')!), isFalse);
    expect(tenthsInRange(parseTenths('303', 'f')!), isFalse);
  });
}
