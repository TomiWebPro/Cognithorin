import 'dart:async';

import 'package:flutter/foundation.dart';

/// Waits until [ready] is true, driven by notifications from [notifier].
///
/// `BackendConnectionService.onUnauthorized` recovery is fire-and-forget: the
/// callback returns `void` and the work continues in a `.then()` chain, so a
/// test cannot simply `await` it. The observable signal is the service's
/// `notifyListeners()` after recovery reaches a terminal state.
///
/// Using this helper instead of a bare `Completer.future.timeout(...)` at each
/// call site keeps three things correct in one place:
///   * the listener is added *before* the caller fires the trigger, so the
///     notification cannot be missed;
///   * the wait is driven strictly by notifications, not by the predicate
///     alone: a state that is already `ready` before the trigger must still
///     wait for the post-recovery `notifyListeners()`, otherwise the test
///     could assert before recovery has actually run;
///   * the listener is removed in `finally`, so it cannot observe later
///     notifications or leak past the assertion block.
///
/// [timeout] is a **hang-guard**, not a timing assertion: the predicate, never
/// the clock, decides when waiting ends. It is deliberately generous so a
/// loaded CI runner cannot flake an otherwise deterministic test.
Future<void> waitForNotifier(
  Listenable notifier,
  bool Function() ready, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final done = Completer<void>();
  void listener() {
    if (!done.isCompleted && ready()) done.complete();
  }

  notifier.addListener(listener);
  try {
    await done.future.timeout(timeout);
  } finally {
    notifier.removeListener(listener);
  }
}

/// Arms a one-shot callback via [arm] and waits for it to fire.
///
/// Some recovery outcomes are signalled with a dedicated callback rather than
/// a generic notification (e.g. `BackendConnectionService.onReconnected`).
/// Waiting on that callback keeps the assertion tied to the real signal.
/// [timeout] is only a hang-guard, never a timing assertion.
Future<void> waitForSignal(
  void Function(VoidCallback onSignal) arm, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final done = Completer<void>();
  arm(done.complete);
  await done.future.timeout(timeout);
}
