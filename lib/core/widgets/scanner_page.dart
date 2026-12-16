import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'dart:async';

import '../scan_sound.dart';
import 'movable_shutter.dart';
import 'scan_trigger.dart';
import '../theme/app_theme.dart';
import 'ui.dart';

/// What a continuous scan did, shown over the camera.
class ScanFeedback {
  const ScanFeedback(this.message, {this.ok = false, this.finished = false, this.pending = false});

  final String message;
  final bool ok;

  /// Still being looked up; the result comes later, so no sound yet.
  final bool pending;

  /// Nothing left to scan: the scanner closes.
  final bool finished;
}

/// Full-screen barcode / QR scanner. Pops with the first scanned value.
///
/// The value is only a shipment number candidate: callers look it up on the server and
/// check eligibility before using it.
class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key, this.title = 'Scan shipment', this.onCode});

  final String title;

  /// Set for continuous scanning: called per code, the camera stays open.
  final ScanFeedback Function(String code)? onCode;

  static Future<void> scanMany(
    BuildContext context, {
    required String title,
    required ScanFeedback Function(String code) onCode,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ScannerPage(title: title, onCode: onCode),
    ),
  );

  static Future<String?> scan(BuildContext context, {String title = 'Scan shipment'}) =>
      Navigator.of(context)
          .push<String>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => ScannerPage(title: title)));

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  // Reads all the time; a code is taken only when Scan is pressed (see ScanTrigger).
  final _controller = MobileScannerController();
  late final _press = _PressToScan(this, _take);
  bool _done = false;
  ScanFeedback? _feedback;

  @override
  void dispose() {
    _press.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    _press.seen(capture);
  }

  void _take(String value) {
    if (_done) return;
    if (widget.onCode case final onCode?) {
      final f = onCode(value);
      ScanSound.of(f);
      setState(() => _feedback = f);
      if (f.finished) {
        _done = true;
        Navigator.of(context).pop();
      }
      return;
    }
    _done = true;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      flexibleSpace: const AppBarGradient(),
      title: Text(widget.title),
      actions: [IconButton(tooltip: 'Torch', icon: const Icon(Icons.flash_on), onPressed: _controller.toggleTorch)],
    ),
    body: Stack(
      children: [
        MobileScanner(
          controller: _controller,
          onDetect: _onDetect,
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? 'Camera permission is needed to scan. Allow it in Settings, or type the shipment no. instead.'
                    : 'Camera could not start. Type the shipment no. instead.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
        Center(
          child: Container(
            width: 260,
            height: 180,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 2),
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        if (_feedback case final f?)
          Positioned(
            left: 16,
            right: 16,
            top: 16,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: f.ok ? AppColors.success : AppColors.danger,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                f.message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 110,
          child: Text(
            _press.hint ?? 'Point at the label barcode or QR code, then press Scan. Drag the button to move it.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _press.hint == null ? Colors.white : const Color(0xFFFFB4B4),
              fontWeight: _press.hint == null ? FontWeight.w400 : FontWeight.w700,
            ),
          ),
        ),
        MovableShutter(
          spotKey: 'full',
          initial: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: ScanShutterButton(waiting: _press.waiting, onPressed: _press.press, large: true),
          ),
        ),
      ],
    ),
  );
}

/// Press-to-scan state shared by both camera views: feeds camera reads to a
/// [ScanTrigger], and says so when a press found no code.
class _PressToScan {
  _PressToScan(this._state, this._take);

  final State _state;
  final void Function(String code) _take;
  final _trigger = ScanTrigger();
  Timer? _timeout;

  /// "No barcode seen…" after a press that found nothing; cleared by the next press.
  String? hint;

  bool get waiting => _trigger.armed;

  void seen(BarcodeCapture capture) {
    final value = capture.barcodes.map((b) => b.rawValue?.trim()).nonNulls.where((v) => v.isNotEmpty).firstOrNull;
    if (value == null) return;
    final code = _trigger.seen(value, DateTime.now());
    if (code != null) _deliver(code);
  }

  void press() {
    hint = null;
    final code = _trigger.press(DateTime.now());
    if (code != null) return _deliver(code);
    _refresh();
    _timeout?.cancel();
    _timeout = Timer(_trigger.wait + const Duration(milliseconds: 50), () {
      if (!_trigger.timedOut(DateTime.now())) return;
      ScanSound.error();
      hint = 'No barcode seen. Hold the label inside the frame and press Scan again.';
      _refresh();
    });
  }

  void _deliver(String code) {
    _timeout?.cancel();
    _refresh();
    _take(code);
  }

  void _refresh() {
    if (_state.mounted) {
      // ignore: invalid_use_of_protected_member
      _state.setState(() {});
    }
  }

  void dispose() => _timeout?.cancel();
}

/// The Scan button on the camera: a code is taken only when this is pressed.
class ScanShutterButton extends StatelessWidget {
  const ScanShutterButton({super.key, required this.waiting, required this.onPressed, this.large = false});

  final bool waiting;
  final VoidCallback onPressed;
  final bool large;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    key: const Key('scan-shutter'),
    style: FilledButton.styleFrom(
      backgroundColor: waiting ? AppColors.warning : AppColors.primary,
      foregroundColor: Colors.white,
      shape: const StadiumBorder(),
      padding: large
          ? const EdgeInsets.symmetric(horizontal: 36, vertical: 16)
          : const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      minimumSize: Size(large ? 180 : 120, large ? 56 : 40),
      textStyle: TextStyle(fontSize: large ? 18 : 15, fontWeight: FontWeight.w800),
    ),
    onPressed: onPressed,
    icon: Icon(waiting ? Icons.hourglass_top : Icons.qr_code_scanner, size: large ? 26 : 20),
    label: Text(waiting ? 'Scanning…' : 'Scan'),
  );
}

/// Builds the camera that sits inside a page above its list.
typedef InlineScannerBuilder = Widget Function({
  required ScanFeedback Function(String code) onCode,
  required VoidCallback onClose,
});

/// A provider so tests can put a fake camera in its place.
final inlineScannerProvider = Provider<InlineScannerBuilder>(
  (ref) =>
      ({required onCode, required onClose}) => InlineScanner(onCode: onCode, onClose: onClose),
);

/// Press-to-scan camera shown as a strip inside a page, so what was scanned stays visible
/// below it. The page shows each result; this only reports codes and buzzes.
class InlineScanner extends StatefulWidget {
  const InlineScanner({super.key, required this.onCode, required this.onClose});

  final ScanFeedback Function(String code) onCode;
  final VoidCallback onClose;

  @override
  State<InlineScanner> createState() => _InlineScannerState();
}

class _InlineScannerState extends State<InlineScanner> {
  // Reads all the time; a code is taken only when Scan is pressed (see ScanTrigger).
  final _controller = MobileScannerController();
  // The page's onCode decides the result and plays its sound.
  late final _press = _PressToScan(this, (code) => widget.onCode(code));

  @override
  void dispose() {
    _press.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) => _press.seen(capture);

  Widget _round(IconData icon, String tooltip, VoidCallback onPressed) => Material(
    color: Colors.black54,
    shape: const CircleBorder(),
    child: IconButton(
      tooltip: tooltip,
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, color: Colors.white),
      onPressed: onPressed,
    ),
  );

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 48),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Camera permission is needed. Allow it in Settings, or close the camera and type the shipment no.'
                      : 'Camera could not start. Close it and type the shipment no.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              height: 2,
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: AppColors.danger,
                boxShadow: [BoxShadow(color: AppColors.danger.withValues(alpha: 0.6), blurRadius: 6)],
              ),
            ),
          ),
          if (_press.hint case final hint?)
            Positioned(
              left: 8,
              right: 8,
              bottom: 54,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
                  child: Text(
                    hint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFFFFB4B4), fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          // Floats over the whole screen, so it can be dragged down to the thumb
          // while the camera strip stays at the top.
          ScreenShutter(
            spotKey: 'inline_screen',
            initial: const Alignment(0.9, 0.45),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: ScanShutterButton(waiting: _press.waiting, onPressed: _press.press, large: true),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: Row(
              children: [
                _round(Icons.flash_on, 'Torch', _controller.toggleTorch),
                const SizedBox(width: 4),
                _round(Icons.close, 'Close camera', widget.onClose),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// The last camera result, shown under the camera strip, with progress on the right.
class ScanResultBar extends StatelessWidget {
  const ScanResultBar({super.key = const Key('scan-result'), required this.last, required this.trailing});

  final ScanFeedback? last;

  /// Progress shown on the right, such as 2/3.
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final f = last;
    final (bg, fg, border, icon) = switch (f?.ok) {
      true => (const Color(0xFFE1F5EE), const Color(0xFF085041), AppColors.success, Icons.check_circle),
      false => (const Color(0xFFFCEBEB), const Color(0xFF791F1F), AppColors.danger, Icons.error),
      null => (Colors.white, AppColors.textSecondary, const Color(0xFFD3D1C7), Icons.qr_code_scanner),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: border),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              f?.message ?? 'Point at a label and press Scan',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            trailing,
            style: TextStyle(color: fg, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}
