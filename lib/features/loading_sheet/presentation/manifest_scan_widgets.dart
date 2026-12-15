import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/scanner_page.dart';

/// Opens the continuous scanner. A provider so tests can feed codes without a camera.
typedef ManifestScanner = Future<void> Function(
  BuildContext context, {
  required String title,
  required ScanFeedback Function(String code) onCode,
});

final manifestScannerProvider = Provider<ManifestScanner>((ref) => ScannerPage.scanMany);

/// Secure-store key for the "Scan every piece" switch ('1' on, '0' off).
const everyPieceKey = 'manifest_scan_every_piece';
