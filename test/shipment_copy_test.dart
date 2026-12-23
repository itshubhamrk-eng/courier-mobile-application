import 'dart:async';
import 'dart:io';

import 'package:branch_ops/router.dart';

import 'package:branch_ops/features/documents/document_service.dart';
import 'package:branch_ops/features/documents/pdf_documents.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ShipmentCopyData data({String? mode = 'PAID'}) => ShipmentCopyData(
    letterhead: const Letterhead(
      name: 'Test Couriers',
      address: '12 MG Road, Pune 411001',
      gstNumber: '27ABCDE1234F1Z5',
      mobile: '9800000000',
    ),
    shipmentNumber: 'DKT-9001',
    trackingNumber: 'AWB123',
    packages: 2,
    bookingDate: DateTime(2026, 11, 28),
    fromLabel: 'Pune Shivajinagar',
    toLabel: 'Satara',
    senderName: 'Asha Traders',
    senderAddress: '12 Market Road, Pune',
    senderContact: '9876543210',
    receiverName: 'Ravi Kumar',
    receiverAddress: '4 Station Road, Satara',
    receiverContact: '9123456780',
    actualWeight: 10,
    chargeableWeight: 14.4,
    length: 40,
    width: 30,
    height: 30,
    invoiceValue: 1500,
    declaredValue: 1500,
    paymentMode: mode,
    totalCharges: 501.5,
    gst: 30,
    netTotal: 531.5,
    remarks: 'Handle with care',
    bookedBy: 'Shubham',
  );

  Future<pw.ThemeData> theme() async => pdfTheme(
    await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
  );

  test('the printed total is the net amount: extra charges are already in it', () {
    final a = copyAmounts({
      'netAmount': 450,
      'gstAmount': 68.4,
      'otherCharges': 20,
      'appointmentDeliveryCharge': 10,
      'doorDeliveryCharge': 15,
      'toPayCharge': 50,
      'dodCodCharge': 5,
    })!;
    expect(a.total, 450);
    expect(a.beforeGst, closeTo(381.6, 0.001));
    expect(copyAmounts(null), isNull);
  });

  test('shipment copy: one A4 page with customer, POD and office copies', () async {
    final bytes = await buildShipmentCopy(data(), await theme());
    final text = String.fromCharCodes(bytes);
    expect(text.startsWith('%PDF'), isTrue);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text), hasLength(1));
    expect(shipmentCopyLabels, ['CUSTOMER COPY', 'POD COPY', 'OFFICE COPY']);
    final out = Platform.environment['SHIPMENT_COPY_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  test('credit and to-pay copies build too', () async {
    for (final mode in ['CREDIT', 'TO PAY', null]) {
      expect(await buildShipmentCopy(data(mode: mode), await theme()), isNotEmpty);
    }
  });

  testWidgets('track result offers Shipment copy and Print labels', (t) async {
    final c = await pumpSignedInApp(t, (r) async {
      if (r.path == '/api/v1/shipments/track/AWB123') {
        return (
          status: 200,
          body: ok({'id': 'shp-1', 'shipmentNumber': 'DKT-9001', 'trackingNumber': 'AWB123', 'status': 'BOOKED'}),
        );
      }
      return (status: 200, body: ok(null));
    });
    unawaited(c.read(routerProvider).push('/track?awb=AWB123'));
    await t.pumpAndSettle();

    expect(find.text('Shipment copy'), findsOneWidget);
    expect(find.text('Print labels'), findsOneWidget);
  });
}
