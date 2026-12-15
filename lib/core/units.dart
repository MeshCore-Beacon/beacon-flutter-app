/// Display units. The wire is always Celsius; [unit] is the instance's 'c' or 'f'.
double toDisplayTemp(double celsius, String unit) =>
    unit == 'f' ? celsius * 9 / 5 + 32 : celsius;

double fromDisplayTemp(double value, String unit) =>
    unit == 'f' ? (value - 32) * 5 / 9 : value;

String tempSymbol(String unit) => unit == 'f' ? '°F' : '°C';

String formatTemp(double celsius, String unit, {int digits = 1}) =>
    '${toDisplayTemp(celsius, unit).toStringAsFixed(digits)} ${tempSymbol(unit)}';

/// A distance for display. The wire is always km; [unit] is the instance's
/// 'metric' or 'imperial'. One decimal below 10, whole numbers from there.
String formatDistanceKm(double km, String unit) {
  final imperial = unit == 'imperial';
  final value = imperial ? km / 1.609344 : km;
  final tenths = (value * 10).round() / 10;
  final text = tenths < 10
      ? tenths.toStringAsFixed(1)
      : value.round().toString();
  return '$text ${imperial ? 'mi' : 'km'}';
}
