import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../core/widgets/state_views.dart';
import '../../core/widgets/ui.dart';
import '../printer/thermal_print_sheet.dart';
import 'document_service.dart';
import 'pdf_documents.dart';

export 'pdf_documents.dart' show LabelSize;

/// Opens a generated PDF with the system print and share actions.
Future<void> openDocument(
  BuildContext context, {
  required String title,
  required String fileName,
  required Future<Uint8List> Function() build,
  bool bluetoothLabels = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => DocumentPage(title: title, fileName: fileName, build: build, bluetoothLabels: bluetoothLabels),
  ),
);

class DocumentPage extends StatefulWidget {
  const DocumentPage({
    super.key,
    required this.title,
    required this.fileName,
    required this.build,
    this.bluetoothLabels = false,
  });

  final String title;

  /// 72×60 mm labels: also offer printing straight to a Bluetooth label printer.
  final bool bluetoothLabels;
  final String fileName;
  final Future<Uint8List> Function() build;

  @override
  State<DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<DocumentPage> {
  late Future<Uint8List> _pdf = widget.build();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      flexibleSpace: const AppBarGradient(),
      title: Text(widget.title),
      actions: [
        if (widget.bluetoothLabels)
          IconButton(
            tooltip: 'Bluetooth print',
            icon: const Icon(Icons.bluetooth),
            onPressed: () async {
              final pdf = await _pdf;
              if (context.mounted) await showThermalPrintSheet(context, pdf);
            },
          ),
      ],
    ),
    body: FutureBuilder<Uint8List>(
      future: _pdf,
      builder: (context, snap) {
        if (snap.hasError) {
          return ErrorView(error: snap.error!, onRetry: () => setState(() => _pdf = widget.build()));
        }
        if (!snap.hasData) return const LoadingView(message: 'Preparing document…');
        final bytes = snap.data!;
        return PdfPreview(
          build: (_) => bytes,
          pdfFileName: widget.fileName,
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          allowPrinting: true,
          allowSharing: true,
        );
      },
    ),
  );
}

/// Web "Shipment Copy" (customer, POD and office copies on one A4 page).
Future<void> openShipmentCopy(BuildContext context, WidgetRef ref, String shipmentId, String shipmentNumber) =>
    openDocument(
      context,
      title: 'Shipment copy $shipmentNumber',
      fileName: 'shipment-copy-$shipmentNumber.pdf',
      build: () => ref.read(documentServiceProvider).shipmentCopy(shipmentId),
    );

/// One label per package of a shipment, on [size] stock.
Future<void> openLabels(
  BuildContext context,
  WidgetRef ref,
  String shipmentId,
  String shipmentNumber,
  LabelSize size,
) => openDocument(
  context,
  title: 'Labels $shipmentNumber · ${size.title}',
  fileName: 'label-$shipmentNumber-${size.name}.pdf',
  build: () => ref.read(documentServiceProvider).label(shipmentId, size: size),
  bluetoothLabels: size == LabelSize.thermal72x60,
);
