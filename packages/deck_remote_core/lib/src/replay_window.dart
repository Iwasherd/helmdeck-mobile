const int remoteReplayWindowSize = 1024;

/// Accepts each sequence number once. Chunked frames can complete out of
/// order, so numbers inside the window below the highest one seen are still
/// accepted the first time.
class RemoteReplayWindow {
  RemoteReplayWindow({this.size = remoteReplayWindowSize});

  final int size;
  final Set<int> _seen = {};
  int _max = 0;

  bool accept(Object? seq) {
    if (seq is! int || seq < 1 || _seen.contains(seq) || seq <= _max - size) {
      return false;
    }
    _seen.add(seq);
    if (seq > _max) _max = seq;
    _seen.removeWhere((old) => old <= _max - size);
    return true;
  }
}
