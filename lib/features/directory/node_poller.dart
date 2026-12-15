import 'package:flutter/material.dart';

import '../../core/json.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../atlas/atlas_widgets.dart' show formatCount;
import 'directory_widgets.dart';
import 'foreign_source.dart';
import 'node_chips.dart';
import 'poll_access.dart';

const _mono = 'JetBrainsMono';

enum PollerSeatKind { own, requested, free, notOffered }

/// One seat per slot the radio has: own, requested, free, then any not offered.
List<PollerSeatKind> pollerSeats(Json slots) {
  int n(String key) => (number(slots[key]) ?? 0).round().clamp(0, 256);
  final max = n('max');
  final seats = [
    for (var i = 0; i < n('own'); i++) PollerSeatKind.own,
    for (var i = 0; i < n('requested'); i++) PollerSeatKind.requested,
    for (var i = 0; i < n('free'); i++) PollerSeatKind.free,
  ];
  while (seats.length < max) {
    seats.add(PollerSeatKind.notOffered);
  }
  return seats.take(max).toList();
}

String _fill(String key, Map<String, Object?> values) {
  final count = values['count'];
  var text = trKey(key, count: count is int ? count : null);
  for (final MapEntry(:key, :value) in values.entries) {
    text = text.replaceAll('{{$key}}', '$value');
  }
  return text;
}

String _snr(dynamic value) {
  final n = number(value);
  return n == null ? '—' : n.toStringAsFixed(2);
}

String _rssi(dynamic value) {
  final n = number(value);
  return n == null ? '—' : '${n.round()}';
}

/// A slot in the seat meter, also the swatch in its legend.
class PollerSeat extends StatelessWidget {
  const PollerSeat(this.kind, {super.key, this.height = 12});
  final PollerSeatKind kind;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: CustomPaint(
      painter: _SeatPainter(kind, BeaconColors.of(context).border),
    ),
  );
}

class _SeatPainter extends CustomPainter {
  const _SeatPainter(this.kind, this.border);
  final PollerSeatKind kind;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(.5),
      const Radius.circular(2),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    switch (kind) {
      case PollerSeatKind.own:
        canvas.drawRRect(box, Paint()..color = pollerColor);
      case PollerSeatKind.requested:
        canvas.save();
        canvas.clipRRect(box);
        final stripe = Paint()
          ..color = pollerColor
          ..strokeWidth = 2;
        for (var x = -size.height; x < size.width; x += 5) {
          canvas.drawLine(
            Offset(x, size.height),
            Offset(x + size.height, 0),
            stripe,
          );
        }
        canvas.restore();
        canvas.drawRRect(box, line..color = pollerColor);
      case PollerSeatKind.free:
        line.color = border;
        final path = Path()..addRRect(box);
        for (final metric in path.computeMetrics()) {
          for (var d = 0.0; d < metric.length; d += 5) {
            canvas.drawPath(metric.extractPath(d, d + 3), line);
          }
        }
      case PollerSeatKind.notOffered:
        canvas.drawRRect(box, Paint()..color = border.withValues(alpha: .45));
    }
  }

  @override
  bool shouldRepaint(_SeatPainter old) =>
      old.kind != kind || old.border != border;
}

/// A `/poller` answer with repeaters but no claim: an observer in local mode.
bool isLocalPollerAnswer(Json data) =>
    data['claim'] is! Map && rows(data['targets']).isNotEmpty;

/// The Poller view of a node: its slots and the repeaters it polls.
class NodePollerSection extends StatelessWidget {
  const NodePollerSection({super.key, required this.data, this.onOpenNode});

  /// The answer of `/nodes/{id}/poller`.
  final Json data;
  final void Function(String nodeId)? onOpenNode;

  @override
  Widget build(BuildContext context) {
    final colors = BeaconColors.of(context);
    final body = _body(colors);
    if (data['signalMissing'] != true) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_signalMissing(colors), body],
    );
  }

  /// Why this observer is only a backup poller: its feed carries no SNR or RSSI.
  Widget _signalMissing(BeaconColors colors) {
    final brokers = [
      for (final b
          in data['strippingBrokers'] is List
              ? data['strippingBrokers'] as List
              : const [])
        if (textOf(b).isNotEmpty) textOf(b),
    ];
    // Only a claim made for this server takes part in its election.
    final elected =
        data['claim'] is Map && object(data['claim'])['foreign'] != true;
    final style = TextStyle(fontSize: 12, height: 1.35, color: colors.normal);
    return Container(
      key: const ValueKey('poller-signal-missing'),
      margin: const EdgeInsets.symmetric(vertical: 7),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: .08),
        border: Border.all(color: colors.warning.withValues(alpha: .45)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 16, color: colors.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  trKey('signalStripping.pollerTitle'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.warning,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  brokers.isEmpty
                      ? trKey('signalStripping.pollerNoNames')
                      : _fill('signalStripping.pollerBrokers', {
                          'count': brokers.length,
                          'brokers': brokers.join(', '),
                        }),
                  style: style,
                ),
                if (elected) ...[
                  const SizedBox(height: 4),
                  Text(trKey('signalStripping.pollerBackup'), style: style),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BeaconColors colors) {
    final claim = data['claim'] is Map ? object(data['claim']) : null;
    final foreignReadings = (number(data['foreignReadings24h']) ?? 0).round();
    if (isLocalPollerAnswer(data)) return _local(colors, foreignReadings);
    if (claim == null) {
      // No claim but foreign readings: an observer that only sends readings.
      if (foreignReadings > 0) {
        return section(trKey('nodePoller.tab'), [
          Align(alignment: Alignment.centerRight, child: foreignChip()),
          const SizedBox(height: 4),
          _line(
            trKey('nodePoller.readings24h'),
            formatCount(foreignReadings.toDouble()),
            colors,
          ),
        ]);
      }
      return section(trKey('nodePoller.slots'), [
        _note(trKey('nodePoller.noClaim'), colors),
      ]);
    }
    final stale = claim['live'] == false;
    final targets = rows(data['targets']);
    // A foreign claim is named by the header's Foreign poller chip.
    final badges = [if (claim['signed'] == true) signedChip(colors.success)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section(trKey('nodePoller.slots'), [
          ..._summary(claim, stale, colors, badges),
          PollerKey(data: data),
        ]),
        section(trKey('nodePoller.targets'), [
          if (targets.isEmpty)
            _note(trKey('nodePoller.noTargets'), colors)
          else
            Opacity(
              opacity: stale ? .5 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, t) in targets.indexed) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _card(t, colors, claim['foreign'] == true),
                  ],
                ],
              ),
            ),
        ]),
      ],
    );
  }

  /// Local mode: the repeaters it sent readings for, with no claim to show.
  Widget _local(BeaconColors colors, int foreignReadings) {
    final targets = rows(data['targets']);
    final readings = (number(data['readings24h']) ?? foreignReadings).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section(trKey('nodePoller.readings24h'), [
          // Same row as a claim's slot count: number, unit, tag at the right.
          Row(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      formatCount(readings.toDouble()),
                      key: const ValueKey('poller-local-readings'),
                      style: TextStyle(
                        fontFamily: _mono,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: colors.bright,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        trKey('localPoller.readingsUnit'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: _mono,
                          fontSize: 12,
                          color: colors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              localChip(),
            ],
          ),
          const SizedBox(height: 6),
          KeyedSubtree(
            key: const ValueKey('poller-local-note'),
            child: _note(trKey('localPoller.note'), colors),
          ),
        ]),
        section(trKey('nodePoller.targets'), [
          for (final (i, t) in targets.indexed) ...[
            if (i > 0) const SizedBox(height: 8),
            _card(t, colors, true, local: true),
          ],
        ]),
      ],
    );
  }

  Widget _note(String text, BeaconColors colors) =>
      Text(text, style: TextStyle(fontSize: 12, color: colors.muted));

  Widget _line(String title, String value, BeaconColors colors) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$title ',
            style: TextStyle(color: colors.dim),
          ),
          TextSpan(
            text: value,
            style: TextStyle(color: colors.normal),
          ),
        ],
      ),
      style: const TextStyle(fontFamily: _mono, fontSize: 12),
    ),
  );

  // badges sit right of the count, where the repeater cards carry their tags.
  List<Widget> _summary(
    Json claim,
    bool stale,
    BeaconColors colors,
    List<Widget> badges,
  ) {
    // A foreign observer takes no requests here, so its request seats mean nothing.
    final foreign = claim['foreign'] == true;
    final slots = object(claim['slots']);
    int n(String key) => (number(slots[key]) ?? 0).round();
    final seats = pollerSeats(
      foreign ? {'max': slots['max'], 'own': slots['own']} : slots,
    );
    // Minutes between polls of a target; older servers and firmware leave it out.
    final interval = number(claim['pollIntervalMinutes'])?.round();
    final notOffered = seats
        .where((s) => s == PollerSeatKind.notOffered)
        .length;
    Widget legend(PollerSeatKind kind, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 12, child: PollerSeat(kind, height: 8)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontFamily: _mono,
              fontSize: 11,
              color: colors.muted,
            ),
          ),
        ),
      ],
    );
    Widget line(String title, String value) => _line(title, value, colors);
    return [
      Row(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '${n('used')}'),
                      TextSpan(
                        text: ' / ${n('max')}',
                        style: TextStyle(color: colors.dim),
                      ),
                    ],
                  ),
                  style: TextStyle(
                    fontFamily: _mono,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: colors.bright,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    trKey('nodePoller.slotsUsed'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: _mono,
                      fontSize: 12,
                      color: colors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final b in badges) ...[const SizedBox(width: 6), b],
        ],
      ),
      const SizedBox(height: 8),
      Opacity(
        opacity: stale ? .4 : 1,
        child: Semantics(
          key: const ValueKey('poller-meter'),
          container: true,
          image: true,
          label: _fill('nodePoller.meter', {
            'used': n('used'),
            'max': n('max'),
          }),
          child: ExcludeSemantics(
            child: Row(
              children: [
                for (final (i, kind) in seats.indexed) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(child: PollerSeat(kind)),
                ],
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 7),
      Wrap(
        spacing: 12,
        runSpacing: 3,
        children: [
          legend(
            PollerSeatKind.own,
            _fill('nodePoller.own', {'count': n('own')}),
          ),
          if (!foreign) ...[
            legend(
              PollerSeatKind.requested,
              _fill('nodePoller.requested', {'count': n('requested')}),
            ),
            legend(
              PollerSeatKind.free,
              _fill('nodePoller.free', {'count': n('free')}),
            ),
          ],
          if (notOffered > 0 && !foreign)
            legend(
              PollerSeatKind.notOffered,
              _fill('nodePoller.notOffered', {'count': notOffered}),
            ),
        ],
      ),
      const SizedBox(height: 7),
      if (stale)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            _fill('nodePoller.stale', {'age': age(claim['receivedAt'])}),
            style: TextStyle(
              fontFamily: _mono,
              fontSize: 12,
              color: colors.warning,
            ),
          ),
        )
      else
        line(trKey('nodePoller.lastClaim'), age(claim['receivedAt'])),
      Opacity(
        opacity: stale ? .5 : 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!foreign)
              line(
                trKey('nodePoller.requests'),
                trKey(
                  claim['acceptsRequests'] == true
                      ? 'nodePoller.accepting'
                      : 'nodePoller.notAccepting',
                ),
              ),
            if (interval != null && interval > 0)
              line(
                trKey('nodePoller.pollInterval'),
                interval % 60 == 0
                    ? trKey('nodePoller.everyHours', count: interval ~/ 60)
                    : trKey('nodePoller.everyMinutes', count: interval),
              ),
            line(
              trKey('nodePoller.readings24h'),
              formatCount(number(data['readings24h'])?.roundToDouble() ?? 0),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _tag(String text, Color color, {Color? fill, Color? border}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: fill,
          border: Border.all(color: border ?? Colors.transparent),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          text.toUpperCase(),
          maxLines: 1,
          style: TextStyle(
            fontFamily: _mono,
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: .5,
            height: 1.2,
            color: color,
          ),
        ),
      );

  (String, Color)? _state(Json t, BeaconColors colors) {
    final state = textOf(t['state']);
    return switch (state) {
      '' => null,
      'ok' => (trKey('nodePoller.state.ok'), colors.success),
      'pending' => (trKey('nodePoller.state.pending'), colors.muted),
      'no_reply' => (
        _fill('nodePoller.state.noReply', {
          'count': (number(t['misses']) ?? 0).round(),
        }),
        colors.warning,
      ),
      'not_direct' => (trKey('nodePoller.state.notDirect'), colors.danger),
      'login_failed' => (trKey('nodePoller.state.loginFailed'), colors.danger),
      'admin_stop' => (trKey('nodePoller.state.adminStop'), colors.danger),
      _ => (state, colors.muted),
    };
  }

  /// The reading's signature checked out; a tap explains it, as the claim's Signed chip does.
  Widget _signedTag(Color green) {
    final text = trKey('pollerReading.signedExplain');
    return Tooltip(
      key: const ValueKey('reading-signed'),
      message: text,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 12),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Semantics(
        container: true,
        button: true,
        label: trKey('pollerReading.signedLabel'),
        hint: text,
        excludeSemantics: true,
        child: _tag(
          trKey('foreignObservers.signed'),
          green,
          fill: green.withValues(alpha: .09),
          border: green.withValues(alpha: .3),
        ),
      ),
    );
  }

  /// An origin tag read off the newest signed reading; a tap says so.
  Widget _readingOrigin(Widget tag, String label) {
    final text = trKey('pollerOrigin.fromReading');
    return Tooltip(
      key: const ValueKey('origin-from-reading'),
      message: text,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 12),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Semantics(
        container: true,
        button: true,
        label: label,
        hint: text,
        excludeSemantics: true,
        child: tag,
      ),
    );
  }

  // A foreign claim's targets are all unassigned here, so the role tag is left off.
  // [local] also drops what only a claim tells: last reply, SNR, evidence.
  Widget _card(
    Json t,
    BeaconColors colors,
    bool foreign, {
    bool local = false,
  }) => LayoutBuilder(
    builder: (context, box) =>
        _cardBody(t, colors, box.maxWidth, foreign, local),
  );

  Widget _cardBody(
    Json t,
    BeaconColors colors,
    double width,
    bool foreign,
    bool local,
  ) {
    final name = textOf(t['name']);
    final nodeId = textOf(t['nodeId']);
    final open = onOpenNode;
    // A claim made for another server, or no claim, says nothing of origin here.
    final fromReading = foreign || local;
    final requested = fromReading
        ? t['latestReadingRequested']
        : t['requested'] == true;
    final originLabel = switch (requested) {
      true => trKey('nodePoller.originRequested'),
      false => trKey('nodePoller.originOwn'),
      _ => null,
    };
    final origin = originLabel == null
        ? null
        : requested == true
        ? _tag(
            originLabel,
            colors.primary,
            fill: colors.primary.withValues(alpha: .1),
          )
        : _tag(
            originLabel,
            colors.normal,
            fill: colors.muted.withValues(alpha: .12),
          );
    final role = textOf(t['role']);
    final state = _state(t, colors);
    final snr = number(t['claimedSnr']);
    final evidence = (number(t['evidenceCount']) ?? 0).round();
    // Adverts heard on a feed that strips signal data come with no SNR.
    final evidenceSnr = number(t['evidenceSnr']);
    final signal = snr == null
        ? colors.normal
        : snr >= 10
        ? colors.success
        : snr >= 5
        ? colors.warning
        : colors.danger;
    final signed = t['latestReadingSigned'] == true;
    Widget stat(String title, String value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: _mono,
              fontSize: 9,
              letterSpacing: .5,
              color: colors.dim,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: _mono,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
    Widget ago(String title, dynamic value) => value == null
        ? stat(title, trKey('nodePoller.never'), colors.dim)
        : stat(title, age(value), colors.normal);
    final onTap = nodeId.isEmpty || open == null ? null : () => open(nodeId);
    final shown = name.isEmpty ? shortKey(t['publicKey']) : name;
    return InkWell(
      key: ValueKey('poller-target-${textOf(t['publicKey'])}'),
      borderRadius: BorderRadius.circular(4),
      // The name is the control a screen reader gets; the card is a wider target.
      excludeFromSemantics: true,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    container: true,
                    button: onTap != null,
                    label: shown,
                    onTap: onTap,
                    excludeSemantics: true,
                    child: Text(
                      shown,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: _mono,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: .3,
                        fontStyle: name.isEmpty ? FontStyle.italic : null,
                        color: name.isEmpty ? colors.dim : colors.primary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Tags wrap under each other rather than crowd out the name.
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * .65),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      if (origin != null)
                        fromReading
                            ? _readingOrigin(origin, originLabel!)
                            : origin,
                      if (!foreign)
                        switch (role) {
                          'poller' => _tag(
                            trKey('nodePoller.rolePoller'),
                            pollerColor,
                            border: pollerColor.withValues(alpha: .55),
                          ),
                          'standby' => _tag(
                            _fill('nodePoller.roleStandby', {
                              'rank': number(t['rank'])?.round() ?? '',
                            }).trim(),
                            colors.normal,
                            border: colors.border,
                          ),
                          _ => _tag(
                            trKey('nodePoller.roleUnassigned'),
                            colors.dim,
                            border: colors.borderSubtle,
                          ),
                        },
                      if (signed) _signedTag(colors.success),
                    ],
                  ),
                ),
              ],
            ),
            if (state != null && !local) ...[
              const SizedBox(height: 5),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: state.$2,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      state.$1,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: _mono,
                        fontSize: 11,
                        color: state.$2,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 7),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!local) ...[
                  ago(trKey('nodePoller.lastReply'), t['lastOk']),
                  const SizedBox(width: 8),
                  stat(trKey('nodePoller.snr'), _snr(t['claimedSnr']), signal),
                  const SizedBox(width: 8),
                ],
                // Uncoloured: the SNR beside it is the claim's, not this reading's.
                stat(
                  trKey('pollerReading.rssi'),
                  _rssi(t['latestReadingRssi']),
                  colors.normal,
                ),
                const SizedBox(width: 8),
                ago(trKey('nodePoller.reading'), t['latestReadingAt']),
              ],
            ),
            // Servers that do not report access leave the key out.
            if (t.containsKey('access'))
              Padding(
                key: const ValueKey('target-access'),
                padding: const EdgeInsets.only(top: 7),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${trKey('pollAccess.access')} ',
                        style: TextStyle(color: colors.dim),
                      ),
                      TextSpan(
                        text: accessLabel(t),
                        style: TextStyle(color: accessColor(t, colors)),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: _mono, fontSize: 11),
                ),
              ),
            if (!local) const SizedBox(height: 7),
            if (!local)
              Text(
                evidence == 0
                    ? trKey('nodePoller.noEvidence')
                    : evidenceSnr == null
                    ? _fill('signalStripping.heardNoSignal', {
                        'count': evidence,
                      })
                    : _fill('nodePoller.evidence', {
                        'count': evidence,
                        'snr': _snr(evidenceSnr),
                      }),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: _mono,
                  fontSize: 11,
                  color: evidence > 0 ? colors.muted : colors.dim,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
