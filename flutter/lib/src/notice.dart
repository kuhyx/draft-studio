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

  /// The words.
  final String text;

  /// Whether something failed.
  final bool isError;
}
