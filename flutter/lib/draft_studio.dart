/// Draft Studio inside another Flutter app.
///
/// Put a [DraftStudioView] on a screen, with a [DraftSeed] that names the
/// draft and a [DraftLink] that reaches the server. A [DraftListView] shows
/// all drafts.
library;

import 'package:draft_studio/src/draft_link.dart';
import 'package:draft_studio/src/draft_list_view.dart';
import 'package:draft_studio/src/draft_studio_view.dart';
import 'package:draft_studio/src/models.dart';

export 'package:relay_http_flutter/relay_http_flutter.dart'
    show RelayFirebaseConfig;

export 'src/draft_link.dart';
export 'src/draft_list_view.dart';
export 'src/draft_studio_view.dart';
export 'src/models.dart' show DraftSeed;
