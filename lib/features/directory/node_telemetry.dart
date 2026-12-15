import 'package:flutter/material.dart';

import '../../core/account.dart';
import '../../core/api.dart';
import '../../core/json.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../core/units.dart';
import '../analytics/charts.dart';
import '../analytics/transforms.dart';
import '../atlas/atlas.dart' show hourMs;
import 'directory_widgets.dart';
import 'foreign_source.dart';
import 'node_chips.dart';
import 'poll_access.dart';
import 'telemetry_request.dart';

const _ranges = {'24h': '24h', '7d': '168h', '30d': '720h'};
const _intervalMs = {'24h': hourMs, '168h': 6 * hourMs, '720h': 24 * hourMs};

/// Node types the poller reads, as the server names them.
bool isPolledNodeType(String? typeName) => const {
  'repeater',
  'room server',
  'room_server',
}.contains((typeName ?? '').toLowerCase());

/// The last point that carries [key]; fields come from different points.
double? latestReading(List<Json> points, String key) {
  for (final p in points.reversed) {
    final v = number(p[key]);
    if (v != null) return v;
  }
  return null;
}

/// "4.23 V · 16.5 °C" (in [unit]) from the newest battery and temperature, or null for neither.
String? readingsLine(List<Json> points, String unit) {
  final mv = latestReading(points, 'batteryMv');
  final c = latestReading(points, 'temperatureC');
  final parts = [
    if (mv != null) '${(mv / 1000).toStringAsFixed(2)} V',
    if (c != null) formatTemp(c, unit),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Whether any point carries a value a chart in this section draws.
bool hasChartData(List<Json> points) =>
    const [
      'batteryMv',
      'temperatureC',
      'noiseFloorDb',
      'airtimeTxSecs',
      'airtimeRxSecs',
    ].any((k) => points.any((p) => number(p[k]) != null)) ||
    [
      'temperatureC',
      for (final m in sensorMetrics) m.key,
    ].any((k) => sensorChannels(points, k).isNotEmpty);

/// A sensor measurement the section charts, one line per channel.
typedef SensorMetric = ({String key, String title, String unit, double scale});

/// Sensor temperature is not here: it joins the temperature chart.
const List<SensorMetric> sensorMetrics = [
  (key: 'humidityPct', title: 'humidity', unit: '%', scale: 1),
  (key: 'pressureHpa', title: 'pressure', unit: ' hPa', scale: 1),
  (key: 'gasOhms', title: 'gas', unit: ' kΩ', scale: .001),
  (key: 'iaq', title: 'airQuality', unit: '', scale: 1),
  (key: 'voltageV', title: 'sensorVoltage', unit: ' V', scale: 1),
  (key: 'currentA', title: 'current', unit: ' A', scale: 1),
  (key: 'powerW', title: 'power', unit: ' W', scale: 1),
  (key: 'distanceM', title: 'distance', unit: ' m', scale: 1),
  (key: 'percent', title: 'moisture', unit: '%', scale: 1),
  (key: 'luminosityLux', title: 'light', unit: ' lux', scale: 1),
];

int? _channel(Json sensor) => number(sensor['channel'])?.toInt();

/// The channels that carry [key] in some point, lowest first.
List<int> sensorChannels(List<Json> points, String key) => {
  for (final p in points)
    for (final s in rows(p['sensors']))
      if (number(s[key]) != null) ?_channel(s),
}.toList()..sort();

/// [points] as one sensor channel reported them, for [telemetrySeries]: every
/// point keeps its time, so a reading without the channel breaks the line.
List<Json> sensorPoints(List<Json> points, int channel) => [
  for (final p in points)
    {
      for (final s in rows(p['sensors']))
        if (_channel(s) == channel) ...s,
      't': p['t'],
    },
];

String channelLabel(int channel) =>
    trKey('sensors.channel').replaceAll('{{n}}', '$channel');

/// "Calibrating (1/3)" for a gas sensor still learning, "Calibrated (3/3)"
/// at 3, null for anything that is not an accuracy.
String? iaqStatus(Object? accuracy) => switch (accuracy) {
  final int n when n == 3 => trKey('sensors.calibrated'),
  final int n when n >= 0 && n < 3 => trKey(
    'sensors.calibrating',
  ).replaceAll('{{n}}', '$n'),
  _ => null,
};

/// The accuracy beside [channel]'s newest air quality index, or null when
/// that reading has none that makes sense.
int? newestIaqAccuracy(List<Json> points, int channel) {
  num? newest;
  Object? accuracy;
  for (final p in points) {
    final t = number(p['t']) ?? 0;
    if (newest != null && t < newest) continue;
    for (final s in rows(p['sensors'])) {
      if (_channel(s) != channel || number(s['iaq']) == null) continue;
      newest = t;
      accuracy = s['iaqAccuracy'];
    }
  }
  // JSON may write a whole number as 3.0.
  return accuracy is num &&
          accuracy == accuracy.roundToDouble() &&
          accuracy >= 0 &&
          accuracy <= 3
      ? accuracy.toInt()
      : null;
}

/// Amber while the sensor learns, green once it is calibrated.
Color iaqColor(int accuracy, BeaconColors colors) =>
    accuracy == 3 ? colors.success : colors.warning;

/// The calibration chip; a tap says what the number means. Null for no accuracy.
NodeChip? iaqChip(int? accuracy, BeaconColors colors) {
  final status = iaqStatus(accuracy);
  return status == null
      ? null
      : NodeChip(
          key: const ValueKey('chip-iaq'),
          color: iaqColor(accuracy!, colors),
          label: status.toUpperCase(),
          tooltip: status,
          explanation: trKey('sensors.accuracyHelp'),
        );
}

/// The accuracy the air quality chart's header shows: that of a lone channel.
int? airQualityAccuracy(List<Json> points) {
  final channels = sensorChannels(points, 'iaq');
  return channels.length == 1
      ? newestIaqAccuracy(points, channels.single)
      : null;
}

/// The air quality lines. Several channels each say their own calibration.
Map<String, List<ChartPoint>> airQualitySeries(
  List<Json> points,
  int bucketMs,
) {
  final channels = sensorChannels(points, 'iaq');
  String label(int channel) {
    final status = channels.length > 1
        ? iaqStatus(newestIaqAccuracy(points, channel))
        : null;
    final name = channelLabel(channel);
    return status == null ? name : '$name · $status';
  }

  return {
    for (final channel in channels)
      label(channel): telemetrySeries(
        sensorPoints(points, channel),
        'iaq',
        bucketMs,
      ),
  };
}

/// One series per channel that carries [key], named by channel.
Map<String, List<ChartPoint>> sensorSeries(
  List<Json> points,
  String key,
  int bucketMs, {
  double scale = 1,
  double Function(double)? convert,
}) => {
  for (final channel in sensorChannels(points, key))
    channelLabel(channel): telemetrySeries(
      sensorPoints(points, channel),
      key,
      bucketMs,
      scale: scale,
      convert: convert,
    ),
};

/// One chart series. A bucket the server left out, or one without this field, is a
/// null point, so the line breaks instead of bridging the gap.
List<ChartPoint> telemetrySeries(
  List<Json> points,
  String key,
  int bucketMs, {
  double scale = 1,
  double Function(double)? convert,
}) {
  final out = <ChartPoint>[];
  for (var i = 0; i < points.length; i++) {
    final t = number(points[i]['t']) ?? 0;
    final v = number(points[i][key]);
    out.add(ChartPoint(t, v == null ? null : convert?.call(v) ?? v * scale));
    final next = i + 1 < points.length ? number(points[i + 1]['t']) : null;
    if (next != null && next - t > bucketMs * 1.5) {
      out.add(ChartPoint(t + bucketMs, null));
    }
  }
  return out;
}

/// Counter seconds as a percent of the time they cover. A point with no span, or one
/// that computes above 100, has no value.
List<ChartPoint> airtimeSeries(List<Json> points, String key, int bucketMs) {
  final seconds = telemetrySeries(points, key, bucketMs);
  final out = <ChartPoint>[];
  var i = 0;
  for (final p in seconds) {
    double? y;
    final real = i < points.length && number(points[i]['t']) == p.x;
    if (real) {
      final span = number(points[i]['counterSpanSecs']);
      i++;
      if (p.y != null && span != null && span > 0) {
        final pct = p.y! / span * 100;
        y = pct > 100 ? null : pct;
      }
    }
    out.add(ChartPoint(p.x, y));
  }
  return out;
}

/// Polled readings for a repeater or room server. Draws nothing when the server has
/// polling off, the route is absent, or the node has no readings and no poller.
class NodeTelemetrySection extends StatefulWidget {
  const NodeTelemetrySection({
    super.key,
    required this.api,
    required this.nodeId,
    required this.onOpen,
    this.account,
    this.publicKey = '',
  });
  final ApiClient api;
  final String nodeId;
  final void Function(String, String) onOpen;

  /// With a signed-in account the section offers "Request telemetry".
  final AccountState? account;
  final String publicKey;
  @override
  State<NodeTelemetrySection> createState() => _NodeTelemetrySectionState();
}

class _NodeTelemetrySectionState extends State<NodeTelemetrySection> {
  String range = '7d';
  bool enabled = false, hidden = false, loaded = false, failed = false;
  // Set once the server's features are known, so the request block does not
  // flash on its own before the section shows.
  bool checked = false;
  // Once a chart has shown, a failed reload keeps the section instead of hiding it.
  bool chartShown = false;
  Json telemetry = {}, polling = {};
  String tempUnit = 'c';
  int generation = 0, rangeToken = 0;

  @override
  void initState() {
    super.initState();
    start();
  }

  @override
  void didUpdateWidget(covariant NodeTelemetrySection old) {
    super.didUpdateWidget(old);
    if (old.api != widget.api || old.nodeId != widget.nodeId) {
      loaded = hidden = enabled = failed = chartShown = checked = false;
      polling = telemetry = {};
      start();
    }
  }

  @override
  void dispose() {
    generation++;
    super.dispose();
  }

  Future<void> start() async {
    final token = ++generation;
    bool current() => mounted && token == generation;
    final features = await widget.api.features();
    if (!current()) return;
    tempUnit = features.temperatureUnit;
    if (!features.polling) {
      setState(() => checked = true);
      return;
    }
    enabled = true;
    // The poller is a nicety: if its route fails the charts still show.
    final pollerFuture = widget.api
        .nodePolling(widget.nodeId)
        .catchError((Object _) => <String, dynamic>{});
    await loadTelemetry();
    final p = await pollerFuture;
    if (!current()) return;
    setState(() => polling = p);
  }

  Future<void> loadTelemetry() async {
    final token = generation, mine = ++rangeToken;
    try {
      final t = await widget.api.nodeTelemetry(
        widget.nodeId,
        range: _ranges[range]!,
      );
      if (!mounted || token != generation || mine != rangeToken) return;
      setState(() {
        checked = true;
        telemetry = t;
        hidden = failed = false;
        chartShown = chartShown || hasChartData(rows(t['points']));
        loaded = true;
      });
    } catch (e) {
      if (!mounted || token != generation || mine != rangeToken) return;
      // Only a 404 means no such route; other failures keep the section and retry.
      final missing = e is ApiException && e.status == 404;
      setState(() {
        checked = true;
        hidden = missing;
        failed = !missing;
        loaded = true;
      });
    }
  }

  Widget _request({bool standalone = false, String? pollerShown}) {
    final account = widget.account;
    if (account == null) return const SizedBox.shrink();
    return TelemetryRequestBlock(
      key: ValueKey('request:${widget.nodeId}:$standalone'),
      api: widget.api,
      account: account,
      nodeId: widget.nodeId,
      publicKey: widget.publicKey,
      onOpen: widget.onOpen,
      standalone: standalone,
      foreignKnown: foreignReporters(polling).isNotEmpty,
      pollerShown: pollerShown,
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = _section(context);
    if (shown != null) return shown;
    // No readings to show, but the user can still ask for them.
    return checked ? _request(standalone: true) : const SizedBox.shrink();
  }

  /// The telemetry section, or null when it has nothing to show.
  Widget? _section(BuildContext context) {
    // A first-load failure stays quiet: nothing has shown, so there is nothing to keep.
    if (!enabled || hidden || !loaded || (failed && !chartShown)) {
      return null;
    }
    final points = rows(telemetry['points']);
    final poller = object(polling['poller']);
    final standbys = rows(polling['standbys']);
    final foreign = foreignReporters(polling);
    final foreignTag = telemetryForeignTag(
      telemetryForeign(telemetry),
      local: allLocalReporters(polling),
    );
    if (!failed &&
        points.isEmpty &&
        poller.isEmpty &&
        foreign.isEmpty &&
        telemetry['polled'] != true) {
      return null;
    }
    final colors = BeaconColors.of(context);
    final bucketMs =
        _intervalMs[telemetry['range']] ?? _intervalMs[_ranges[range]]!;
    // A slower poll can skip hourly buckets. A reading without a particular field must still break that line.
    final bridges = <(double, double)>{};
    if (bucketMs == hourMs) {
      for (var i = 1; i < points.length; i++) {
        final from = number(points[i - 1]['t']), to = number(points[i]['t']);
        if (from == null || to == null) continue;
        if (to - from == 2 * hourMs || to - from == 3 * hourMs) {
          bridges.add((from, to));
        }
      }
    }
    bool has(String key) => points.any((p) => number(p[key]) != null);
    // Readings come hours apart, so a lone point needs its dot to be seen.
    Widget chart(
      String title,
      Map<String, List<ChartPoint>> series,
      String unit, {
      Widget? trailing,
    }) => AnalyticsCard(
      title: title,
      trailing: trailing,
      child: TimeChart(
        unit: unit,
        showSingleSeriesToggle: false,
        showDots: true,
        bridgeGaps: bridges.isNotEmpty,
        bridgeSpans: bridges,
        series: series,
      ),
    );
    final name = textOf(poller['name'], tr('Unknown'));
    final sensorTemperature = sensorSeries(
      points,
      'temperatureC',
      bucketMs,
      convert: (c) => toDisplayTemp(c, tempUnit),
    );
    return FoldSection(
      id: 'node-telemetry',
      title: trKey('nodeTelemetry.title'),
      summary: poller.isEmpty && polling['latestReadingAt'] == null
          ? ''
          : [
              trKey(
                poller.isNotEmpty
                    ? 'nodePanel.polled'
                    : 'nodeTelemetry.lastReading',
              ),
              if (polling['latestReadingAt'] != null)
                age(polling['latestReadingAt']),
            ].join(' · '),
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: range,
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          items: [
            DropdownMenuItem(
              value: '24h',
              child: Text(trKey('nodeTelemetry.range24h')),
            ),
            DropdownMenuItem(
              value: '7d',
              child: Text(trKey('nodeTelemetry.range7d')),
            ),
            DropdownMenuItem(
              value: '30d',
              child: Text(trKey('nodeTelemetry.range30d')),
            ),
          ],
          onChanged: (v) {
            if (v == null || v == range) return;
            setState(() => range = v);
            loadTelemetry();
          },
        ),
        if (foreignTag != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(alignment: Alignment.centerLeft, child: foreignTag),
          ),
        const SizedBox(height: 12),
        if (failed) ...[
          Text(
            trKey('nodeTelemetry.failed'),
            style: TextStyle(fontSize: 12, color: colors.danger),
          ),
          TextButton.icon(
            onPressed: loadTelemetry,
            icon: const Icon(Icons.refresh),
            label: Text(tr('Retry')),
          ),
        ] else if (points.isEmpty)
          Text(
            trKey(
              telemetry['polled'] == true
                  ? 'nodeTelemetry.empty'
                  : 'nodeTelemetry.waiting',
            ),
            style: TextStyle(fontSize: 12, color: colors.muted),
          ),
        if (has('batteryMv'))
          chart(trKey('nodeTelemetry.battery'), {
            trKey('nodeTelemetry.batterySeries'): telemetrySeries(
              points,
              'batteryMv',
              bucketMs,
              scale: .001,
            ),
          }, ' V'),
        if (has('temperatureC') || sensorTemperature.isNotEmpty)
          chart(
            trKey('nodeTelemetry.temperature')
                .replaceAll('{{unit}}', tempSymbol(tempUnit)),
            {
              if (has('temperatureC'))
                trKey('nodeTelemetry.temperatureSeries'): telemetrySeries(
                  points,
                  'temperatureC',
                  bucketMs,
                  convert: (c) => toDisplayTemp(c, tempUnit),
                ),
              ...sensorTemperature,
            },
            ' ${tempSymbol(tempUnit)}',
          ),
        if (has('noiseFloorDb'))
          chart(trKey('nodeTelemetry.noiseFloor'), {
            trKey('nodeTelemetry.noiseFloorSeries'): telemetrySeries(
              points,
              'noiseFloorDb',
              bucketMs,
            ),
          }, ' dBm'),
        if (has('airtimeTxSecs') || has('airtimeRxSecs'))
          chart(trKey('nodeTelemetry.airtime'), {
            'RX': airtimeSeries(points, 'airtimeRxSecs', bucketMs),
            'TX': airtimeSeries(points, 'airtimeTxSecs', bucketMs),
          }, '%'),
        for (final m in sensorMetrics)
          if ((m.key == 'iaq'
                  ? airQualitySeries(points, bucketMs)
                  : sensorSeries(points, m.key, bucketMs, scale: m.scale))
              case final lines when lines.isNotEmpty)
            chart(
              trKey('sensors.${m.title}'),
              lines,
              m.unit,
              trailing: m.key == 'iaq'
                  ? iaqChip(airQualityAccuracy(points), colors)
                  : null,
            ),
        if (poller.isNotEmpty || polling['latestReadingAt'] != null)
          InkWell(
            key: const ValueKey('poll-line'),
            onTap: textOf(poller['observerId']).isEmpty
                ? null
                : () => widget.onOpen('observer', textOf(poller['observerId'])),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 7,
                    color: poller.isNotEmpty
                        ? colors.success
                        : colors.dim.withValues(alpha: .3),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        trKey(
                          poller.isNotEmpty
                              ? 'nodePanel.polled'
                              : 'nodeTelemetry.lastReading',
                        ),
                        if (polling['latestReadingAt'] != null)
                          age(polling['latestReadingAt']),
                        if (poller.isNotEmpty) '${trKey('nodePanel.by')} $name',
                        if (standbys.isNotEmpty)
                          trKey(
                            'nodeTelemetry.standbys',
                            count: standbys.length,
                          ),
                      ].join(' · '),
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                  ),
                  if (accessChip(poller, colors) case final chip?) ...[
                    const SizedBox(width: 8),
                    chip,
                  ],
                  if (poller.isNotEmpty)
                    const Icon(Icons.chevron_right, size: 16),
                ],
              ),
            ),
          ),
        // Only the elected poller: a standby's access says nothing of these readings.
        if (pollAccess(poller) == 'guest') GrantHint(poller: poller),
        // Asked for by the owner: a repeater polled twice should say so.
        if (poller.isNotEmpty && foreign.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: foreignChip(
              key: const ValueKey('also-checked'),
              label: trKey('foreignObservers.alsoChecked'),
            ),
          ),
        if (foreign.isNotEmpty)
          ..._alsoReported(foreign, colors, also: poller.isNotEmpty),
        _request(pollerShown: poller.isEmpty ? null : name),
      ],
    );
  }

  /// Foreign observers that check this node; never its poller or a standby.
  /// [also] is false when no poller of this server checks it.
  List<Widget> _alsoReported(
    List<Json> foreign,
    BeaconColors colors, {
    bool also = true,
  }) => [
    Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Text(
        trKey(
          also
              ? 'foreignObservers.alsoReportedBy'
              : 'foreignObservers.reportedBy',
        ),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    for (final f in foreign)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                key: ValueKey('foreign-${textOf(f['observerId'])}'),
                // Its Poller view shows what it says it checks.
                onTap: textOf(f['observerId']).isEmpty
                    ? null
                    : () => widget.onOpen(
                        'observerPoller',
                        textOf(f['observerId']),
                      ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      textOf(f['name'], tr('Unknown')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: colors.primary),
                    ),
                    if ([
                          // Older servers send no `local`.
                          if (f['claimed'] == false)
                            trKey(
                              f['local'] == false
                                  ? 'foreignObservers.claimStale'
                                  : 'foreignObservers.readingsOnly',
                            ),
                          textOf(f['pollHost']),
                          if (f['latestReadingAt'] != null)
                            age(f['latestReadingAt']),
                        ].where((p) => p.isNotEmpty).join(' · ')
                        case final String line when line.isNotEmpty)
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: colors.muted),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (f['signed'] == true) ...[
              signedChip(colors.success),
              const SizedBox(width: 4),
            ],
            // No claim at all: an observer in local mode.
            if (f['local'] == true)
              localChip(
                key: ValueKey('local-tag-${f['observerId']}'),
                explanation: trKey('localPoller.sourceExplain'),
              )
            else
              foreignChip(key: ValueKey('foreign-tag-${f['observerId']}')),
          ],
        ),
      ),
  ];
}
