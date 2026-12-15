import 'package:flutter/material.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/app_theme.dart';
import 'ui.dart';

/// What a continuous scan did, shown over the camera.
class ScanFeedback {
  const ScanFeedback(this.message, {this.ok = false, this.finished = false});

  final String message;
  final bool ok;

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
  final _controller = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  bool _done = false;
  ScanFeedback? _feedback;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    final value = capture.barcodes.map((b) => b.rawValue?.trim()).nonNulls.where((v) => v.isNotEmpty).firstOrNull;
    if (value == null) return;
    if (widget.onCode case final onCode?) {
      final f = onCode(value);
      f.ok ? HapticFeedback.mediumImpact() : HapticFeedback.vibrate();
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
        const Positioned(
          left: 0,
          right: 0,
          bottom: 40,
          child: Text(
            'Point the camera at the shipment label barcode or QR code',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white),
          ),
        ),
      ],
    ),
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

/// Continuous scanner shown in part of a page, so what was scanned stays visible beside it.
class InlineScanner extends StatefulWidget {
  const InlineScanner({super.key, required this.onCode, required this.onClose});

  final ScanFeedback Function(String code) onCode;
  final VoidCallback onClose;

  @override
  State<InlineScanner> createState() => _InlineScannerState();
}

class _InlineScannerState extends State<InlineScanner> {
  final _controller = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  ScanFeedback? _feedback;
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    final value = capture.barcodes.map((b) => b.rawValue?.trim()).nonNulls.where((v) => v.isNotEmpty).firstOrNull;
    if (value == null) return;
    final f = widget.onCode(value);
    f.ok ? HapticFeedback.mediumImpact() : HapticFeedback.vibrate();
    if (!mounted) return;
    setState(() => _feedback = f);
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  Widget _round(IconData icon, String tooltip, VoidCallback onPressed) => Material(
    color: Colors.black54,
    shape: const CircleBorder(),
    child: IconButton(
      tooltip: tooltip,
      icon: Icon(icon, color: Colors.white),
      onPressed: onPressed,
    ),
  );

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: _controller,
          onDetect: _onDetect,
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? 'Camera permission is needed. Allow it in Settings, or close the camera and type the shipment no.'
                    : 'Camera could not start. Close it and type the shipment no.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
        Center(
          child: FractionallySizedBox(
            widthFactor: 0.6,
            heightFactor: 0.5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: _feedback?.ok == false ? AppColors.danger : Colors.white, width: 2),
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
        if (_feedback case final f?)
          Positioned(
            left: 8,
            right: 104,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: f.ok ? AppColors.success : AppColors.danger,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                f.message,
                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        Positioned(
          top: 6,
          right: 6,
          child: Row(
            children: [
              _round(Icons.flash_on, 'Torch', _controller.toggleTorch),
              const SizedBox(width: 6),
              _round(Icons.close, 'Close camera', widget.onClose),
            ],
          ),
        ),
      ],
    ),
  );
}
