/// Short words for the owner about what just happened.
library;

import 'package:material_ui/material_ui.dart';

/// Something he must hear once.
enum DraftNotice {
  /// The connection gave up before Claude did.
  stillWorking('Working', Icons.hourglass_top),

  /// A screenshot waits for a permission or a login.
  held('Held', Icons.pan_tool_outlined),

  /// What waited is here.
  landed('Answered', Icons.done_all),

  /// What waited is here, but not all of it.
  shotMissing('Incomplete', Icons.broken_image_outlined),

  /// He can log in now.
  loginOpen('Opened', Icons.login),

  /// One browser at a time.
  profileBusy('Busy', Icons.hourglass_top, isError: true),

  /// His own edit came first.
  dropped('Edited', Icons.edit_off_outlined, isError: true),

  /// Claude has nothing to change.
  unchanged('Unchanged', Icons.drag_handle),

  /// The Gmail draft is there.
  inGmail('Gmail', Icons.mark_email_read_outlined),

  /// The text is on the clipboard.
  copied('Copied', Icons.copy),

  /// An older text is in place.
  restored('Restored', Icons.restore),

  /// The PC did not answer.
  offline('Offline', Icons.cloud_off, isError: true),

  /// Only the PC does that.
  needsPc('PC', Icons.computer),

  /// The job went out once and nobody saw its end.
  pcMayHaveIt('Pending', Icons.schedule_send, isError: true),

  /// Claude on the phone asks for a login.
  phoneLogin('Login', Icons.login, isError: true),

  /// The subscription is used up.
  phoneLimit('Limit', Icons.hourglass_disabled, isError: true),

  /// The phone has no network either.
  phoneOffline('Disconnected', Icons.signal_wifi_off, isError: true),

  /// Claude Phone was never set up.
  phoneSetup('Setup', Icons.build_outlined, isError: true),

  /// The small model is not there.
  phoneNoModel('Model', Icons.download, isError: true),

  /// Claude Phone is being updated.
  phoneUpdating('Updating', Icons.system_update, isError: true),

  /// Only Claude can take a text this long.
  phoneTooLong('Long', Icons.content_cut, isError: true),

  /// The phone failed.
  phoneFailed('Failed', Icons.phonelink_erase, isError: true),

  /// Claude failed.
  claude('Unanswered', Icons.error_outline, isError: true),

  /// Gmail failed.
  gmail('Unsaved', Icons.mail_lock, isError: true),

  /// Only approved text leaves.
  notApproved('Unapproved', Icons.how_to_reg_outlined, isError: true),

  /// A mail needs somebody to go to.
  noRecipient('Recipient', Icons.person_add_alt, isError: true),

  /// The text links a picture that is not there.
  missingAsset('Missing', Icons.broken_image_outlined, isError: true),

  /// The server knows no such kind of file.
  badImage('Unsupported', Icons.image_not_supported_outlined, isError: true),

  /// More than the server takes.
  tooLarge('>10 MB', Icons.cloud_upload_outlined, isError: true),

  /// Another device changed the draft.
  stale('Changed', Icons.sync_problem, isError: true),

  /// Anything else.
  failed('Error', Icons.error_outline, isError: true);

  new(this.text, this.icon, {this.isError = false});

  /// The notice for the server's error [code].
  factory fromCode(String code) => switch (code) {
    'claude' => claude,
    'gmail' => gmail,
    'not-approved' => notApproved,
    'no-recipient' => noRecipient,
    'missing-asset' => missingAsset,
    'bad-image' => badImage,
    'profile-busy' => profileBusy,
    'too-large' => tooLarge,
    'stale' || 'no-proposal' => stale,
    _ => failed,
  };

  /// The notice for the code of a failure on the phone. Without Claude Phone
  /// it is as if there were no fallback.
  static DraftNotice fromPhone(String code) => switch (code) {
    'not_installed' => offline,
    'not_logged_in' => phoneLogin,
    'limit' => phoneLimit,
    'offline' => phoneOffline,
    'not_set_up' => phoneSetup,
    'no_local_model' => phoneNoModel,
    'busy_update' => phoneUpdating,
    'too_long' => phoneTooLong,
    _ => phoneFailed,
  };

  /// The one word.
  final String text;

  /// The picture beside the word.
  final IconData icon;

  /// Whether something failed.
  final bool isError;
}
