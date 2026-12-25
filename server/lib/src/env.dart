/// The process environment, as a map a test can change.
library;

import 'dart:io';

/// The variables this process sees.
final Map<String, String> environment = {...Platform.environment};

/// The variable [name]; null when it is unset or empty.
String? getenv(String name) => switch (environment[name]) {
  null || '' => null,
  final value => value,
};
