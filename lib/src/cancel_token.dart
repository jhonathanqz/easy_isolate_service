import 'dart:async';

/// Allows cancelling one or more isolate tasks from the outside.
///
/// Pass the same token to any number of `IsolateService` calls; calling
/// [cancel] aborts all of them:
///
/// * tasks still waiting for a free slot are removed from the queue;
/// * running tasks have their isolate killed immediately.
///
/// The futures of cancelled tasks complete with an
/// `IsolateCancelledException`.
///
/// ```dart
/// final token = IsolateCancelToken();
/// final future = IsolateService.instance.run(heavyWork, cancelToken: token);
/// // later...
/// token.cancel('user left the screen');
/// ```
///
/// A token can only be cancelled once; create a new one for new work.
class IsolateCancelToken {
  /// Creates a token that is not cancelled yet.
  IsolateCancelToken();

  final Completer<void> _completer = Completer<void>();
  final Set<_Listener> _listeners = <_Listener>{};
  String? _reason;

  /// Whether [cancel] has been called.
  bool get isCancelled => _completer.isCompleted;

  /// The reason passed to [cancel], if any.
  String? get reason => _reason;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _completer.future;

  /// Cancels every task using this token.
  ///
  /// Calling this more than once has no effect.
  void cancel([String? reason]) {
    if (isCancelled) return;
    _reason = reason;
    _completer.complete();
    final listeners = List<_Listener>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener.callback();
    }
  }

  /// Registers [callback] to be called synchronously when the token is
  /// cancelled, and returns a function that unregisters it.
  ///
  /// If the token is already cancelled, [callback] is called immediately.
  void Function() addListener(void Function() callback) {
    if (isCancelled) {
      callback();
      return _noop;
    }
    final listener = _Listener(callback);
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  static void _noop() {}
}

// Wrapper giving each registration its own identity, so the same closure can
// be registered (and removed) more than once.
final class _Listener {
  _Listener(this.callback);
  final void Function() callback;
}
