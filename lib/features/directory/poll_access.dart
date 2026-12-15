import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/json.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import 'node_chips.dart';

const _mono = 'JetBrainsMono';
final _keyShape = RegExp(r'^[0-9a-f]{64}$');

/// What a poller's login was given: `guest`, `read_only`, `read_write`, or
/// null when the server does not say.
String? pollAccess(Json source) => switch (source['access']) {
  final String a when const {'guest', 'read_only', 'read_write'}.contains(a) =>
    a,
  _ => null,
};

/// The key a poller logs in with, or null for anything that is not one.
String? pollKey(Json source) => switch (source['pollKey']) {
  final String k when _keyShape.hasMatch(k) => k,
  _ => null,
};

/// The key only when its observer has proven it.
String? verifiedPollKey(Json source) =>
    source['pollKeyVerified'] == true ? pollKey(source) : null;

String grantCommand(String key) => 'setperm $key 1';
String revokeCommand(String key) => 'setperm $key 0';

/// Full or base telemetry, by what the poller's login was given; null when unknown.
NodeChip? accessChip(Json poller, BeaconColors colors) =>
    switch (pollAccess(poller)) {
      null => null,
      'guest' => NodeChip(
        key: const ValueKey('chip-access-base'),
        color: colors.warning,
        label: trKey('pollAccess.base').toUpperCase(),
      ),
      _ => NodeChip(
        key: const ValueKey('chip-access-full'),
        color: colors.success,
        label: trKey('pollAccess.full').toUpperCase(),
      ),
    };

/// "Guest", "Read-only · password"; a dash when the access is not known.
String accessLabel(Json target) {
  final label = switch (pollAccess(target)) {
    'guest' => trKey('pollAccess.guest'),
    'read_only' => trKey('pollAccess.readOnly'),
    'read_write' => trKey('pollAccess.readWrite'),
    _ => null,
  };
  if (label == null) return '-';
  return target['keyMode'] == 'password'
      ? '$label · ${trKey('pollAccess.password')}'
      : label;
}

/// Green for read-only; guest gets less and read/write more than polling needs.
Color accessColor(Json target, BeaconColors colors) =>
    switch (pollAccess(target)) {
      null => colors.dim,
      'read_only' => colors.success,
      _ => colors.warning,
    };

Future<void> _copy(BuildContext context, String value) async {
  await Clipboard.setData(ClipboardData(text: value));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Copied'))));
  }
}

Widget _copyButton(BuildContext context, String value, {Key? key}) =>
    IconButton(
      key: key,
      tooltip: tr('Copy'),
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.copy, size: 15),
      onPressed: () => _copy(context, value),
    );

/// How a repeater's admin lets a guest poller read every sensor. The command
/// shows only for a key the observer has proven.
class GrantHint extends StatefulWidget {
  const GrantHint({super.key, required this.poller});

  /// The `poller` of `/nodes/{id}/polling`.
  final Json poller;

  @override
  State<GrantHint> createState() => _GrantHintState();
}

class _GrantHintState extends State<GrantHint> {
  static const _points = [
    'runBy',
    'gives',
    'reads',
    'cannot',
    'location',
    'lasts',
  ];
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final colors = BeaconColors.of(context);
    final name = textOf(widget.poller['name'], tr('Unknown'));
    String text(String key) =>
        trKey('pollAccess.$key').replaceAll('{{name}}', name);
    final key = verifiedPollKey(widget.poller);
    const style = TextStyle(fontFamily: _mono, fontSize: 11, height: 1.45);
    Widget box(Key boxKey, List<Widget> children) => Container(
      key: boxKey,
      margin: const EdgeInsets.only(top: 2, bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.raised,
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    if (key == null) {
      return box(const ValueKey('grant-hint-unverified'), [
        Text(text('unverified'), style: style.copyWith(color: colors.muted)),
      ]);
    }
    return box(const ValueKey('grant-hint'), [
      Text(text('intro'), style: style.copyWith(color: colors.normal)),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          color: colors.base,
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: SelectableText(
                  grantCommand(key),
                  key: const ValueKey('grant-command'),
                  style: style.copyWith(color: colors.bright),
                ),
              ),
            ),
            _copyButton(
              context,
              grantCommand(key),
              key: const ValueKey('grant-copy'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 4),
      Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          key: const ValueKey('grant-what'),
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(
                  open ? Icons.expand_more : Icons.chevron_right,
                  size: 14,
                  color: colors.dim,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    text('what').toUpperCase(),
                    style: TextStyle(
                      fontFamily: _mono,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .5,
                      color: colors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (open) ...[
        for (final p in _points)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${text('${p}Label')} ',
                    style: TextStyle(color: colors.normal),
                  ),
                  TextSpan(text: text(p)),
                ],
              ),
              style: style.copyWith(color: colors.muted),
            ),
          ),
        Text(text('undo'), style: style.copyWith(color: colors.dim)),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('grant-copy-undo'),
            onPressed: () => _copy(context, revokeCommand(key)),
            icon: const Icon(Icons.copy, size: 14),
            label: Text(text('copyUndo')),
          ),
        ),
      ],
    ]);
  }
}

/// The poller's own key, for its owner to hand to a repeater's admin.
class PollerKey extends StatelessWidget {
  const PollerKey({super.key, required this.data});

  /// The answer of `/nodes/{id}/poller`.
  final Json data;

  @override
  Widget build(BuildContext context) {
    final key = pollKey(data);
    if (key == null) return const SizedBox.shrink();
    final colors = BeaconColors.of(context);
    return Container(
      key: const ValueKey('poll-key'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  trKey('pollAccess.pollingKey').toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: _mono,
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    letterSpacing: .5,
                    color: colors.dim,
                  ),
                ),
              ),
              if (data['pollKeyVerified'] == true) ...[
                const SizedBox(width: 8),
                NodeChip(
                  key: const ValueKey('chip-key-verified'),
                  color: colors.success,
                  label: trKey('pollAccess.keyVerified').toUpperCase(),
                ),
              ],
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  key,
                  key: const ValueKey('poll-key-value'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: _mono,
                    fontSize: 12,
                    color: colors.bright,
                  ),
                ),
              ),
              _copyButton(context, key, key: const ValueKey('poll-key-copy')),
            ],
          ),
          Text(
            trKey('pollAccess.pollingKeyNote'),
            style: TextStyle(fontSize: 11, height: 1.4, color: colors.muted),
          ),
        ],
      ),
    );
  }
}
