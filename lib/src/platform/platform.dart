// Selects the platform implementation: real isolates where `dart:isolate` is
// supported (Android, iOS, desktop, Dart VM), a main-thread fallback on the
// web.
export 'platform_web.dart' if (dart.library.isolate) 'platform_native.dart';
export 'task_handle.dart';
