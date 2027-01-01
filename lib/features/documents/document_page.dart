import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:printing/printing.dart';

import '../../core/widgets/state_views.dart';
import '../printer/thermal_print_sheet.dart';
import 'document_service.dart';
import 'label_picker.dart';
import 'pdf_documents.dart';

export 'pdf_documents.dart' show LabelSize;

/// Opens a generated PDF with the system print and share actions.
Future<void> openDocument(
  BuildContext context, {
  required String title,
  required String fileName,
  required Future<Uint8List> Function() build,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => DocumentPage(title: title, fileName: fileName, build: (_) => build()),
  ),
);

class DocumentPage extends StatefulWidget {
  const DocumentPage({
    super.key,
    required this.title,
    required this.fileName,
    required this.build,
    this.labels,
    this.packages = 1,
  });

  final String title;

  /// Set for labels. Sizes with a roll print on a Bluetooth label printer.
  final LabelSize? labels;
  final String fileName;

  /// Makes the PDF. For labels, with the package numbers to print; null means all of them.
  final Future<Uint8List> Function(List<int>? only) build;

  /// How many labels there are to choose from.
  final int packages;

  @override
  State<DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<DocumentPage> {
  late Future<Uint8List> _pdf = widget.build(null);

  /// Package numbers chosen to print; null prints all.
  List<int>? _only;

  Future<void> _choose() async {
    final picked = await showLabelPicker(context, packages: widget.packages, chosen: _only);
    if (picked == null || !mounted) return;
    setState(() {
      _only = picked.length == widget.packages ? null : picked;
      // ignore(): a failure is shown by the FutureBuilder, which may not be listening yet.
      _pdf = widget.build(_only)..ignore();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      bottom: widget.labels == null || widget.packages < 2
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        switch (_only) {
                          null => 'All ${widget.packages} labels',
                          final only => 'Labels ${labelRanges(only)} of ${widget.packages}',
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(onPressed: _choose, child: const Text('Choose labels')),
                  ],
                ),
              ),
            ),
    ),
    body: FutureBuilder<Uint8List>(
      future: _pdf,
      builder: (context, snap) {
        if (snap.hasError) {
          return ErrorView(error: snap.error!, onRetry: () => setState(() => _pdf = widget.build(_only)));
        }
        if (!snap.hasData) return const LoadingView(message: 'Preparing document…');
        final bytes = snap.data!;
        return PdfPreview(
          // The preview keeps its first PDF, so a new choice of labels needs a new one.
          key: ObjectKey(bytes),
          build: (_) => bytes,
          initialPageFormat: widget.labels == LabelSize.a4 ? PdfPageFormat.a4 : null,
          pdfFileName: widget.fileName,
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          // The phone's own print screen never lists a Bluetooth label printer, so for
          // labels the print button opens the app's printer list instead.
          allowPrinting: widget.labels?.roll == null,
          allowSharing: true,
          actions: [
            if (widget.labels case final size? when size.roll != null)
              PdfPreviewAction(
                icon: const Icon(Icons.print),
                onPressed: (context, _, _) => showThermalPrintSheet(
                  context,
                  bytes,
                  size,
                  onOtherPrinter: () => Printing.layoutPdf(name: widget.fileName, onLayout: (_) => bytes),
                ),
              ),
          ],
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

/// One label per package of a shipment, on [size] stock. [packages] lets the user print only
/// some of them, e.g. the ones a printer missed.
Future<void> openLabels(
  BuildContext context,
  WidgetRef ref,
  String shipmentId,
  String shipmentNumber,
  LabelSize size, {
  required int packages,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => DocumentPage(
      title: 'Labels $shipmentNumber · ${size.title}',
      fileName: 'label-$shipmentNumber-${size.name}.pdf',
      build: (only) => ref.read(documentServiceProvider).label(shipmentId, size: size, only: only),
      labels: size,
      packages: packages,
    ),
  ),
);
