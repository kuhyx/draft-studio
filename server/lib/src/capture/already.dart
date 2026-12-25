/// A click whose target is gone because the state it leads to is already in
/// effect.
///
/// kuhy's cyber_Folks walk (2026-11-27): "ZALOGUJ JAKO" impersonates the
/// account owner, and the panel keeps that server-side for an hour. Every later
/// run starts in the owner's view, where the button does not exist, so the
/// click was a no-target and the whole walk dropped. A missing click target is
/// not an error when the walk's goal after that click is met: the next `wait`
/// text is visible (and the next shot's highlight resolves), on the page the
/// run is on, or on the origin root, where the click would have landed. Then
/// the click is skipped (logged) and the walk goes on; otherwise the NoTarget
/// stands.
///
/// A skipped click leaves the walk where the click would have (the panel's side
/// menu shows „Domeny” on every page, so the goal held on the wrong page). A
/// click that names where it `lands` (spec.dart) opens that page and checks the
/// goal there only. A click without `lands` is checked here, then on the root.
///
/// Nothing is clicked or sent: the only navigation is a GET of the landing page
/// or the origin root.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/lookup.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart' as policy;
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/log.dart';

/// (text of the wait right after the click, highlight of the next session
/// shot), null when absent.
///
/// The look-ahead ends at the next click, goto or second wait; a fresh shot
/// does not depend on the session's state and is passed over.
(String?, Aim?) goal(List<Step> plan, int index) {
  String? wait;
  for (final step in plan.skip(index + 1)) {
    if (step.kind == 'wait' && wait == null) {
      wait = step.text;
    } else if (step.kind == 'shot') {
      if (!step.fresh) return (wait, step.aim);
    } else {
      break;
    }
  }
  return (wait, null);
}

/// The wait text shows (polled when [settle], a page that just loaded) and the
/// highlight resolves.
Future<bool> _met(
  Page page,
  String? wait,
  Aim? aim, {
  required bool settle,
}) async {
  if (wait != null && !await (settle ? page.waitFor(wait) : page.seen(wait))) {
    return false;
  }
  if (aim == null) return true;
  try {
    await one(page, null, aim);
  } on errors.NoTarget {
    return false;
  } on errors.Ambiguous {
    // Present: the shot itself reports its ambiguity, as after the click.
  }
  return true;
}

/// Opens where the click lands (unless the run is there) and checks the goal on
/// that page.
Future<bool> _landed(
  Page page,
  String lands,
  String? wait,
  Aim? aim,
  int index,
) async {
  final url = lands == home ? '${policy.origin(await page.url())}/' : lands;
  if (await page.url() != url) await page.goto(url);
  if (await _met(page, wait, aim, settle: true)) {
    log.info(
      "click step $index skipped: its goal '${wait ?? aim?.label()}' is met "
      'where it lands, $url',
    );
    return true;
  }
  return false;
}

/// True when the goal after click step [index] already holds where it lands,
/// else here or on the root.
Future<bool> reached(Page page, List<Step> plan, int index) async {
  final (wait, aim) = goal(plan, index);
  // Nothing to tell "reached" from "never was": the no-target stands.
  if (wait == null && aim == null) return false;
  final lands = plan[index].lands;
  if (lands != null && lands.isNotEmpty) {
    return await _landed(page, lands, wait, aim, index);
  }
  final what = wait ?? aim?.label();
  if (await _met(page, wait, aim, settle: false)) {
    log.info(
      "click step $index skipped: its goal '$what' is already met on this page",
    );
    return true;
  }
  final root = '${policy.origin(await page.url())}/';
  if (await page.url() == root) return false;
  await page.goto(root);
  if (await _met(page, wait, aim, settle: true)) {
    log.info(
      "click step $index skipped: its goal '$what' is already met on $root",
    );
    return true;
  }
  return false;
}
