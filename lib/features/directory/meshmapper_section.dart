import 'package:flutter/material.dart';

import '../../core/json.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../core/units.dart';
import 'directory_widgets.dart';
import 'observer_info.dart' show groupedCount;

/// At most one decimal, with the active language's decimal separator.
String meshMapperNumber(num value) {
  final fixed = value.toStringAsFixed(1);
  final text = fixed.endsWith('.0')
      ? fixed.substring(0, fixed.length - 2)
      : fixed;
  return language == 'en' ? text : text.replaceAll('.', ',');
}

/// One sample set of a repeater's range: how far away the mobiles it heard were.
class MeshMapperRangeStats {
  const MeshMapperRangeStats({
    required this.n,
    required this.p50Km,
    required this.p80Km,
    this.newest,
  });
  final int n;
  final double p50Km, p80Km;
  final int? newest;

  /// Null unless the count and both distances are real numbers.
  static MeshMapperRangeStats? parse(dynamic value) {
    if (value is! Map) return null;
    final n = value['n'], p50 = value['p50Km'], p80 = value['p80Km'];
    if (n is! num || p50 is! num || p80 is! num) return null;
    if (!n.isFinite || !p50.isFinite || !p80.isFinite) return null;
    if (n < 1 || p50 < 0 || p80 < 0) return null;
    final newest = value['newest'];
    return MeshMapperRangeStats(
      n: n.round(),
      p50Km: p50.toDouble(),
      p80Km: p80.toDouble(),
      newest: newest is num && epoch(newest) != null ? newest.round() : null,
    );
  }
}

/// The optional `range` object of a node's `meshmapper` block. [disc] comes
/// from zero-hop discovery pings, [firstHop] from wardriving pings whose first
/// hop was this repeater.
class MeshMapperRange {
  const MeshMapperRange({this.disc, this.firstHop});
  final MeshMapperRangeStats? disc, firstHop;

  /// Null when neither sample set is usable.
  static MeshMapperRange? parse(dynamic value) {
    if (value is! Map) return null;
    final disc = MeshMapperRangeStats.parse(value['disc']);
    final firstHop = MeshMapperRangeStats.parse(value['firstHop']);
    if (disc == null && firstHop == null) return null;
    return MeshMapperRange(disc: disc, firstHop: firstHop);
  }
}

/// MeshMapper's view of a repeater, from the optional `meshmapper` object on
/// node detail. Every string is admin-entered free text: shown as plain text.
class MeshMapperSection extends StatelessWidget {
  const MeshMapperSection({
    super.key,
    required this.data,
    this.distanceUnit = 'metric',
  });
  final Json data;

  /// The instance's distance unit: 'metric' or 'imperial'.
  final String distanceUnit;

  /// False when there is nothing to show; carpeater alone is covered by the
  /// Identity badge.
  static bool hasContent(Json data) {
    final site = object(data['site']);
    return [
          'hardware',
          'power',
          'powerSource',
          'antenna',
          'notes',
        ].any((k) => textOf(site[k]).isNotEmpty) ||
        number(site['heightM']) != null ||
        rows(data['scopes']).isNotEmpty ||
        data['scopesCheckedAt'] != null ||
        list(data['admins']).isNotEmpty ||
        data['defaultScope'] is Map ||
        MeshMapperRange.parse(data['range']) != null;
  }

  static List<dynamic> list(dynamic value) => value is List ? value : const [];

  @override
  Widget build(BuildContext context) {
    final colors = BeaconColors.of(context);
    final site = object(data['site']);
    final dim = TextStyle(fontSize: 11, color: colors.muted);
    String text(String key) => textOf(site[key]);
    String option(String key, String value) {
      final translated = trKey('$key.$value');
      return translated == '$key.$value' ? value : translated;
    }

    final heightM = number(site['heightM']);
    final heightAslM = number(site['heightAslM']);
    final admins = [
      for (final a in list(data['admins']))
        if (textOf(a).isNotEmpty) textOf(a),
    ];
    final defaultScope = data['defaultScope'] is Map
        ? object(data['defaultScope'])
        : null;
    String defaultScopeText(Json scope) {
      final source = textOf(scope['source']);
      final detail = [
        if (source.isNotEmpty) option('meshMapper.scopeSource', source),
        if (scope['updatedAt'] != null) age(scope['updatedAt']),
      ].join(', ');
      final name = textOf(scope['name']);
      final value = scope['state'] == 'named' && name.isNotEmpty
          ? name
          : trKey(
              scope['state'] == 'none'
                  ? 'meshMapper.scopeState.none'
                  : 'meshMapper.scopeState.unknown',
            );
      return detail.isEmpty ? value : '$value ($detail)';
    }

    final range = MeshMapperRange.parse(data['range']);
    Widget rangeRow(MeshMapperRange range) {
      final stats = range.disc ?? range.firstHop!;
      final line =
          trKey(
                range.disc != null
                    ? 'meshMapperRange.disc'
                    : 'meshMapperRange.firstHop',
              )
              .replaceAll(
                '{{p80}}',
                formatDistanceKm(stats.p80Km, distanceUnit),
              )
              .replaceAll('{{n}}', groupedCount(stats.n))
              .replaceAll(
                '{{p50}}',
                formatDistanceKm(stats.p50Km, distanceUnit),
              );
      return factRow(
        trKey('meshMapperRange.label'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              line,
              style: TextStyle(
                fontFamily: 'JetBrainsMono',
                fontSize: 11,
                color: colors.bright,
              ),
            ),
            if (stats.newest != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  trKey('meshMapperRange.newest')
                      .replaceAll('{{date}}', stampDay(stats.newest)),
                  style: dim,
                ),
              ),
          ],
        ),
      );
    }

    final scopes = rows(data['scopes']);
    final checkedAt = data['scopesCheckedAt'];
    final iata = textOf(data['iata']);

    Widget scopeRow(Json s) {
      final how = [
        if (number(s['observedPackets']) case final num n)
          trKey('meshMapper.observedPackets', count: n.toInt())
        else if (s['observedAt'] != null)
          trKey('meshMapper.observed'),
        if (s['reportedAt'] != null) trKey('meshMapper.reported'),
        if (s['uploadedAt'] != null) trKey('meshMapper.uploaded'),
      ].join(' · ');
      final latest = [
        s['observedAt'],
        s['reportedAt'],
        s['uploadedAt'],
      ].map((v) => number(v) ?? 0).fold<num>(0, (a, b) => a > b ? a : b);
      return Padding(
        padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                textOf(s['scope']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'JetBrainsMono',
                  fontSize: 11,
                  color: colors.bright,
                ),
              ),
            ),
            if (how.isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: Text(
                  how,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: dim,
                ),
              ),
            ],
            const Spacer(),
            if (latest > 0) ...[
              const SizedBox(width: 8),
              Tooltip(
                message: stamp(latest),
                child: mono(age(latest), color: colors.muted),
              ),
            ],
          ],
        ),
      );
    }

    return FoldSection(
      id: 'node-meshmapper',
      title: trKey('meshMapper.title'),
      summary: [
        if (iata.isNotEmpty) iata,
        if (scopes.isNotEmpty) trKey('nodePanel.scopes', count: scopes.length),
      ].join(' · '),
      info: [
        iata.isEmpty
            ? trKey('meshMapper.fromMeshMapper')
            : trKey('nodePanel.fromMeshMapperIn').replaceAll('{{iata}}', iata),
        '${trKey('meshMapper.updated')} ${stamp(data['fetchedAt'])}',
      ],
      children: [
        if (text('hardware').isNotEmpty)
          fact(trKey('meshMapper.hardware'), text('hardware')),
        if (text('power').isNotEmpty)
          fact(trKey('meshMapper.power'), text('power')),
        if (text('powerSource').isNotEmpty)
          fact(
            trKey('meshMapper.powerSource'),
            option('meshMapper.powerSources', text('powerSource')),
          ),
        if (text('antenna').isNotEmpty)
          fact(trKey('meshMapper.antenna'), text('antenna')),
        if (heightM != null)
          fact(
            trKey('meshMapper.height'),
            [
              trKey('meshMapper.heightAgl')
                  .replaceAll('{{value}}', meshMapperNumber(heightM)),
              if (heightAslM != null)
                trKey('meshMapper.heightAsl')
                    .replaceAll('{{value}}', meshMapperNumber(heightAslM)),
            ].join(' · '),
          ),
        if (range != null) rangeRow(range),
        if (admins.isNotEmpty)
          fact(trKey('meshMapper.admins'), admins.join(', ')),
        if (defaultScope != null)
          fact(
            trKey('meshMapper.defaultScope'),
            defaultScopeText(defaultScope),
          ),
        if (scopes.isNotEmpty || checkedAt != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 5, bottom: 2),
            child: Text(trKey('meshMapper.confirmedScopes'), style: dim),
          ),
          if (scopes.isNotEmpty)
            ...scopes.map(scopeRow)
          else
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
              child: Row(
                children: [
                  Text(trKey('meshMapper.noConfirmedScopes'), style: dim),
                  const Spacer(),
                  Tooltip(
                    message: stamp(checkedAt),
                    child: mono(age(checkedAt), color: colors.muted),
                  ),
                ],
              ),
            ),
        ],
        if (text('notes').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              text('notes'),
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ),
      ],
    );
  }
}
