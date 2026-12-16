import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where a camera's Scan button was last left, kept on the device.
abstract interface class ShutterSpotStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class _SecureSpots implements ShutterSpotStore {
  static const _storage = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
}

/// Puts [child] (the camera's Scan button) in a [Stack] where staff can drag it to
/// suit their thumb. It stays inside the camera area, and each camera kind
/// ([spotKey]) remembers its own spot, on this device, for next time. A tap still
/// goes to the button; only a drag moves it.
class MovableShutter extends StatefulWidget {
  const MovableShutter({super.key, required this.spotKey, required this.initial, required this.child});

  /// One spot per camera kind, e.g. 'inline' (camera strip) or 'full' (full-screen camera).
  final String spotKey;

  /// Where the button sits until it is moved.
  final Alignment initial;
  final Widget child;

  /// Swapped in tests for an in-memory store.
  static ShutterSpotStore store = _SecureSpots();

  static final Map<String, Alignment> _cache = {};

  @visibleForTesting
  static void clearCache() => _cache.clear();

  static String storageKey(String spotKey) => 'scan_shutter_spot_$spotKey';

  @override
  State<MovableShutter> createState() => _MovableShutterState();
}

class _MovableShutterState extends State<MovableShutter> {
  final _childKey = GlobalKey();
  late Alignment _spot = MovableShutter._cache[widget.spotKey] ?? widget.initial;

  @override
  void initState() {
    super.initState();
    if (!MovableShutter._cache.containsKey(widget.spotKey)) _load();
  }

  Future<void> _load() async {
    final saved = await MovableShutter.store
        .read(MovableShutter.storageKey(widget.spotKey))
        .catchError((Object _) => null);
    final spot = _parse(saved);
    if (spot == null || !mounted) return;
    MovableShutter._cache[widget.spotKey] = spot;
    setState(() => _spot = spot);
  }

  static Alignment? _parse(String? s) {
    final parts = s?.split(',');
    if (parts == null || parts.length != 2) return null;
    final x = double.tryParse(parts[0]);
    final y = double.tryParse(parts[1]);
    if (x == null || y == null) return null;
    return Alignment(x.clamp(-1.0, 1.0), y.clamp(-1.0, 1.0));
  }

  void _drag(DragUpdateDetails d, Size area) {
    final child = _childKey.currentContext?.size ?? Size.zero;
    // Alignment runs -1..1 across the room the button has left to move in.
    final roomX = (area.width - child.width) / 2;
    final roomY = (area.height - child.height) / 2;
    setState(() {
      _spot = Alignment(
        roomX <= 0 ? 0 : (_spot.x + d.delta.dx / roomX).clamp(-1.0, 1.0),
        roomY <= 0 ? 0 : (_spot.y + d.delta.dy / roomY).clamp(-1.0, 1.0),
      );
    });
  }

  void _save() {
    MovableShutter._cache[widget.spotKey] = _spot;
    MovableShutter.store
        .write(MovableShutter.storageKey(widget.spotKey), '${_spot.x},${_spot.y}')
        .catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: LayoutBuilder(
      builder: (context, box) => Align(
        alignment: _spot,
        child: GestureDetector(
          onPanUpdate: (d) => _drag(d, box.biggest),
          onPanEnd: (_) => _save(),
          child: KeyedSubtree(key: _childKey, child: widget.child),
        ),
      ),
    ),
  );
}

/// A [MovableShutter] that floats over the whole screen instead of its own small
/// area, so the camera strip's Scan button can be dragged down to the thumb while
/// the camera stays at the top. Shown for as long as this widget is.
class ScreenShutter extends StatefulWidget {
  const ScreenShutter({super.key, required this.spotKey, required this.initial, required this.child});

  final String spotKey;

  /// Where on the screen the button sits until it is moved.
  final Alignment initial;
  final Widget child;

  @override
  State<ScreenShutter> createState() => _ScreenShutterState();
}

class _ScreenShutterState extends State<ScreenShutter> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: (context) => SafeArea(
      child: Stack(
        children: [MovableShutter(spotKey: widget.spotKey, initial: widget.initial, child: widget.child)],
      ),
    ),
    child: const SizedBox.expand(),
  );
}
