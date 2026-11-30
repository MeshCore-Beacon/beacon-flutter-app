import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/json.dart';
import '../../core/strings.dart';
import '../account/account_section.dart' show confirmAction;
import 'node_chips.dart';

/// Observers this server does not manage. Kept apart from the caution colour
/// of "Possibly foreign", which is about a repeater's position.
const foreignColor = Color(0xFF38BDF8);

/// `none`, `some` or `all` from a telemetry answer; older servers send none.
String telemetryForeign(Json telemetry) => switch (telemetry['foreign']) {
  'some' => 'some',
  'all' => 'all',
  _ => 'none',
};

/// The foreign observers of a polling answer; older servers leave it out.
List<Json> foreignReporters(Json polling) => rows(polling['foreign']);

/// The Foreign tag; a tap shows what it means.
NodeChip foreignChip({String? label, Key? key}) => NodeChip(
  key: key ?? const ValueKey('chip-foreign'),
  color: foreignColor,
  outline: true,
  label: label ?? trKey('foreignObservers.tag').toUpperCase(),
  explanation: trKey('foreignObservers.explain'),
);

/// The Local tag, for an observer in local mode; [explanation] shows on tap.
NodeChip localChip({String? explanation, Key? key}) => NodeChip(
  key: key ?? const ValueKey('chip-local'),
  color: foreignColor,
  outline: true,
  label: trKey('localPoller.tag').toUpperCase(),
  explanation: explanation ?? trKey('localPoller.explain'),
);

/// A poller in local mode, following no server; older servers send no `isLocalPoller`.
bool isLocalPoller(Json node) =>
    node['isPoller'] == true && node['isLocalPoller'] == true;

/// The Poller chip for [node]: foreign, local or plain; null when it does not poll.
NodeChip? pollerChipFor(Json node, {bool iconOnly = false}) =>
    node['isPoller'] != true
    ? null
    : isForeignPoller(node)
    ? foreignPollerChip(iconOnly: iconOnly)
    : isLocalPoller(node)
    ? localPollerChip(iconOnly: iconOnly)
    : pollerChip(iconOnly: iconOnly);

/// A poller following another server; older servers send no `isForeignPoller`.
bool isForeignPoller(Json node) =>
    node['isPoller'] == true && node['isForeignPoller'] == true;

/// Every foreign observer of a polling answer runs in local mode; false for none.
bool allLocalReporters(Json polling) {
  final foreign = foreignReporters(polling);
  return foreign.isNotEmpty && foreign.every((f) => f['local'] == true);
}

NodeChip _localSourceTag(String key, String which, bool bare) => NodeChip(
  key: ValueKey(key),
  color: foreignColor,
  outline: true,
  label: trKey('localPoller.$which').toUpperCase(),
  explanation: bare ? null : telemetrySourceExplanation(true),
);

/// What a source tag means; a row that shows the tag bare says it in its own tip.
String telemetrySourceExplanation(bool local) =>
    trKey(local ? 'localPoller.sourceExplain' : 'foreignObservers.explain');

/// The telemetry section's tag for [foreign], or null for none; [local] words
/// it for readings that all come from local mode observers. [bare] drops the
/// tap explanation, for a row whose own tip carries it.
NodeChip? telemetryForeignTag(
  String foreign, {
  bool local = false,
  bool bare = false,
}) {
  if (foreign != 'all' && foreign != 'some') return null;
  if (local) {
    return _localSourceTag(
      'telemetry-local-$foreign',
      foreign == 'all' ? 'sourceAll' : 'sourceSome',
      bare,
    );
  }
  return NodeChip(
    key: ValueKey('telemetry-foreign-$foreign'),
    color: foreignColor,
    outline: true,
    label: trKey(
      foreign == 'all'
          ? 'foreignObservers.telemetryAll'
          : 'foreignObservers.telemetrySome',
    ).toUpperCase(),
    explanation: bare ? null : telemetrySourceExplanation(false),
  );
}

/// A claim whose signature checked out. It says who sent it, not that it is trusted.
NodeChip signedChip(Color green) => NodeChip(
  key: const ValueKey('chip-signed'),
  color: green,
  label: trKey('foreignObservers.signed').toUpperCase(),
  explanation: trKey('foreignObservers.signedExplain'),
);

Future<bool> confirmForeignPoll(BuildContext context) => confirmAction(
  context,
  title: trKey('foreignObservers.confirmTitle'),
  body: trKey('foreignObservers.confirmBody'),
  action: trKey('foreignObservers.continue'),
);

/// Runs [send]; on 409 foreign_poller asks the user and sends again with the
/// flag. [askFirst] asks before the first try. False when the user declined.
Future<bool> sendAcknowledgingForeign(
  BuildContext context,
  Future<void> Function(bool acknowledge) send, {
  bool askFirst = false,
}) async {
  if (!askFirst) {
    try {
      await send(false);
      return true;
    } on ApiException catch (e) {
      if (e.code != 'foreign_poller') rethrow;
    }
  }
  if (!context.mounted) return false;
  if (!await confirmForeignPoll(context)) return false;
  await send(true);
  return true;
}
