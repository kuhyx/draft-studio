/// Short words for the owner about what just happened.
library;

/// Something he must hear once.
enum DraftNotice {
  /// The connection gave up before Claude did.
  stillWorking('Claude still works on it. The answer will appear here.'),

  /// A screenshot waits for a permission or a login.
  held('Claude needs you before he can take a screenshot. See what he asks.'),

  /// What waited is here.
  landed('Claude has his screenshots. His answer is here.'),

  /// What waited is here, but not all of it.
  shotMissing('Claude answered, but a picture is missing in his text.'),

  /// He can log in now.
  loginOpen('The login window is open on your PC. Claude goes on after it.'),

  /// One browser at a time.
  profileBusy(
    'Another screenshot or login runs on your PC. Try again in a moment.',
    isError: true,
  ),

  /// His own edit came first.
  dropped('You changed that text meanwhile. Ask Claude again.', isError: true),

  /// Claude has nothing to change.
  unchanged('Claude would change nothing here.'),

  /// The Gmail draft is there.
  inGmail('It is in your Gmail drafts. Send it from there.'),

  /// The text is on the clipboard.
  copied('Copied. Paste it into WhatsApp.'),

  /// An older text is in place.
  restored('That text is back. Undo returns to the newer one.'),

  /// The PC did not answer.
  offline(
    'Your PC does not answer. Your text is safe on this device.',
    isError: true,
  ),

  /// Only the PC does that.
  needsPc('That needs your PC.'),

  /// The job went out once and nobody saw its end.
  pcMayHaveIt(
    'Your PC may already have this. Wait until it answers again.',
    isError: true,
  ),

  /// Claude on the phone asks for a login.
  phoneLogin(
    'Your PC does not answer. Open Claude Phone and log in, then try again.',
    isError: true,
  ),

  /// The subscription is used up.
  phoneLimit(
    'Your PC does not answer and Claude is at its limit. Try again later.',
    isError: true,
  ),

  /// The phone has no network either.
  phoneOffline(
    'No PC and no network. Connect, or download the small model in Claude '
    'Phone.',
    isError: true,
  ),

  /// Claude Phone was never set up.
  phoneSetup(
    'Your PC does not answer. Open Claude Phone to set it up.',
    isError: true,
  ),

  /// The small model is not there.
  phoneNoModel(
    'Your PC does not answer. Download the small model in Claude Phone.',
    isError: true,
  ),

  /// Claude Phone is being updated.
  phoneUpdating(
    'Claude Phone is updating. Try again in a few minutes.',
    isError: true,
  ),

  /// Only Claude can take a text this long.
  phoneTooLong(
    'Your PC does not answer, Claude on the phone could not, and this text is '
    'too long for the small model. Try a selection.',
    isError: true,
  ),

  /// The phone failed.
  phoneFailed(
    'Your PC does not answer and the phone could not. Try again.',
    isError: true,
  ),

  /// Claude failed.
  claude('Claude could not answer. Your text is unchanged.', isError: true),

  /// Gmail failed.
  gmail('The Gmail draft could not be saved.', isError: true),

  /// Only approved text leaves.
  notApproved('Approve the text first.', isError: true),

  /// A mail needs somebody to go to.
  noRecipient('Add a recipient first.', isError: true),

  /// The text links a picture that is not there.
  missingAsset('A picture of this draft is missing.', isError: true),

  /// The server knows no such kind of file.
  badImage('This file is not a PNG, JPEG, GIF or WebP picture.', isError: true),

  /// More than the server takes.
  tooLarge('This is too large. 10 MB is the most.', isError: true),

  /// Another device changed the draft.
  stale('The draft just changed. Look at it and try again.', isError: true),

  /// Anything else.
  failed('Something went wrong. Your text is unchanged.', isError: true);

  new(this.text, {this.isError = false});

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

  /// The words.
  final String text;

  /// Whether something failed.
  final bool isError;
}
