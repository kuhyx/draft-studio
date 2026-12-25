/// Exactly one visible element for an aim, or the named failure Claude
/// corrects.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/spec.dart';

/// The one match of [aim]: NoTarget (anchor or element missing) or Ambiguous
/// otherwise.
Future<Target> one(Page page, int? step, Aim aim) async {
  if (aim.within case final within?) {
    final count = await page.anchors(within);
    if (count == 0) {
      throw errors.NoTarget(step, within, await page.labels());
    }
    if (count > 1) throw errors.Ambiguous(step, within, count, []);
  }
  final found = await page.find(aim);
  if (found.isEmpty) {
    throw errors.NoTarget(step, aim.label(), await page.labels());
  }
  if (found.length > 1) {
    throw errors.Ambiguous(
      step,
      aim.label(),
      found.length,
      await page.around(found),
    );
  }
  return found.first;
}
