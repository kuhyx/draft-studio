/// The bases of the server's errors. Their text is the message alone: it
/// goes into job files and logs.
library;

/// An error that prints as its message.
abstract class MessageError implements Exception {
  /// An error that says [message].
  const new([this.message = '']);

  /// What went wrong.
  final String message;

  @override
  String toString() => message;
}

/// A value the server refuses.
class ValueError extends MessageError {
  /// Refuses a value for the reason [message].
  const new([super.message]);
}

/// Something that is not there.
class KeyError extends MessageError {
  /// There is no [message].
  const new([super.message]);
}

/// Something that failed while it ran.
class RuntimeError extends MessageError {
  /// It failed because of [message].
  const new([super.message]);
}
