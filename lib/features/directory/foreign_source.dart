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

/// A poller following another server; older servers send no `isForeignPoller`.
bool isForeignPoller(Json node) =>
    node['isPoller'] == true && node['isForeignPoller'] == true;

/// The Foreign tag beside a node's Poller chip.
NodeChip foreignPollerChip() =>
    foreignChip(key: const ValueKey('chip-foreign-poller'));

/// The telemetry section's tag for [foreign], or null for none.
NodeChip? telemetryForeignTag(String foreign) => switch (foreign) {
  'all' => foreignChip(
    key: const ValueKey('telemetry-foreign-all'),
    label: trKey('foreignObservers.telemetryAll'),
  ),
  'some' => foreignChip(
    key: const ValueKey('telemetry-foreign-some'),
    label: trKey('foreignObservers.telemetrySome'),
  ),
  _ => null,
};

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
