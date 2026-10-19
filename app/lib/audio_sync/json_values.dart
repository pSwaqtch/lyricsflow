/// Validates JSON at the Snapcast boundary without retaining raw server payloads.
library;

Map<String, Object?> jsonObject(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected a JSON object.');
  }
  return value;
}

List<Object?> jsonList(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('Expected a JSON list.');
  }
  return value;
}

String jsonString(Object? value, {bool allowEmpty = false}) {
  if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
    throw const FormatException('Expected a nonempty string.');
  }
  return value;
}

int jsonInt(Object? value) {
  if (value is! int) throw const FormatException('Expected an integer.');
  return value;
}

bool jsonBool(Object? value) {
  if (value is! bool) throw const FormatException('Expected a boolean.');
  return value;
}
