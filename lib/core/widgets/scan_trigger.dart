/// Press-to-scan: the camera keeps reading codes, but one is taken only when the user
/// presses Scan, so a label that merely passes through the frame is never scanned.
///
/// On a press, the code in view right now ([fresh]) is taken; failing that, the next
/// code seen within [wait]. One press takes one code.
class ScanTrigger {
  ScanTrigger({this.fresh = const Duration(milliseconds: 600), this.wait = const Duration(seconds: 3)});

  final Duration fresh;
  final Duration wait;

  String? _last;
  DateTime? _lastAt;
  DateTime? _until;

  /// Waiting for a code after a press.
  bool get armed => _until != null;

  /// A code the camera read; returns it when a press is waiting for one.
  String? seen(String code, DateTime now) {
    _last = code;
    _lastAt = now;
    final until = _until;
    if (until == null || now.isAfter(until)) return null;
    _until = null;
    return code;
  }

  /// Scan pressed: the code in view, or null to wait for the next one.
  String? press(DateTime now) {
    final at = _lastAt;
    if (_last != null && at != null && now.difference(at) <= fresh) {
      _until = null;
      return _last;
    }
    _until = now.add(wait);
    return null;
  }

  /// True once, when a press saw no code in time.
  bool timedOut(DateTime now) {
    final until = _until;
    if (until == null || !now.isAfter(until)) return false;
    _until = null;
    return true;
  }
}
