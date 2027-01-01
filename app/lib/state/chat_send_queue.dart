import 'dart:async';

/// A slow upload, memory read or before-send hook must not let the next
/// prompt reach this conversation first. Only wait for the Host receipt.
class ChatSendQueue {
  Future<void>? _tail;

  Future<bool> run(Future<bool> Function() send) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      return await send();
    } finally {
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }
}
