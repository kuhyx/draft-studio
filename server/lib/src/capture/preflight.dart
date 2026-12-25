/// The one OPTIONS request a capture lets through: a CORS preflight for a read.
///
/// kuhy's decision, 2026-11-27: a single-page app on one origin reads its data
/// from another. The browser first sends an OPTIONS preflight with
/// `Access-Control-Request-Method: GET`; refused, no data call ever goes out
/// and the shot shows a broken page. The preflight carries no data and changes
/// nothing. Any other OPTIONS (no such header, or a write announced) is refused
/// like every non-GET, and so is the write itself.
library;

import 'package:draft_studio_server/src/capture/aim.dart' show pyStrip;
import 'package:draft_studio_server/src/json.dart';

/// The methods that only read.
const reads = ['GET', 'HEAD'];

/// The preflight header naming the method to come.
const header = 'access-control-request-method';

/// The method the header (name in any case) announces, upper-cased, or null.
String? announced(Json headers) {
  final found = headers.entries.where((e) => e.key.toLowerCase() == header);
  final value = found.isEmpty ? '' : '${found.first.value}';
  final method = pyStrip(value).toUpperCase();
  return method.isEmpty ? null : method;
}

/// True for OPTIONS whose announced method is GET or HEAD.
bool isReadPreflight(String method, Json headers) =>
    method == 'OPTIONS' && reads.contains(announced(headers));
