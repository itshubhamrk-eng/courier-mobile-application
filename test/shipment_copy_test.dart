import 'dart:async';
import 'dart:io';

import 'package:branch_ops/router.dart';

import 'package:branch_ops/features/documents/document_service.dart';
import 'package:branch_ops/features/documents/pdf_documents.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ShipmentCopyData data({String mode = 'Paid (PAID)', Uint8List? logo}) => ShipmentCopyData(
    letterhead: Letterhead(
      name: 'Test Couriers',
      address: '12 MG Road, Pune 411001',
      gstNumber: '27ABCDE1234F1Z5',
      mobile: '9800000000',
      website: 'www.example.test',
      logo: logo,
    ),
    shipmentNumber: 'DKT-9001',
    trackingNumber: 'AWB123',
    packages: 2,
    bookingDate: DateTime(2026, 11, 28),
    fromLabel: 'Pune Shivajinagar',
    toLabel: 'Satara',
    senderName: 'Asha Traders',
    senderAddress: '12 Market Road, Pune',
    receiverName: 'Ravi Kumar',
    receiverAddress: '4 Station Road, Satara',
    receiverContact: '9123456780',
    actualWeight: 10,
    chargeableWeight: 14.4,
    volumetricWeight: 14.4,
    length: 40,
    width: 30,
    height: 30,
    invoiceValue: 1500,
    declaredValue: 1500,
    payment: CopyPayment.fromLabel(mode),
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
    for (final mode in ['To Be Billed (TBB)', 'To Pay (TOPAY)', '']) {
      expect(await buildShipmentCopy(data(mode: mode), await theme()), isNotEmpty);
    }
  });

  test('payment mode reads the label as the web copy does', () {
    CopyPayment p(String l) => CopyPayment.fromLabel(l);
    expect(p('Paid (PAID)').text, 'PAID');
    expect(p('To Pay (TOPAY)').text, 'TO PAY');
    expect(p('To Be Billed (TBB)').text, 'CREDIT');
    expect(p('Cash on Delivery (COD)').text, '');
    expect(p('To Be Billed (TBB)').billedLater, isTrue);
    expect(p('Credit (CREDIT)').billedLater, isFalse);
    // Only the receiver's copy of a paid shipment hides the amounts.
    expect(shipmentCopyLabels.where(p('Paid (PAID)').hidesAmounts), ['POD COPY']);
    expect(shipmentCopyLabels.where(p('To Pay (TOPAY)').hidesAmounts), isEmpty);
  });

  test('company logo: PNG and SVG are drawn, a broken file falls back to the name', () async {
    final t = await theme();
    final plain = (await buildShipmentCopy(data(), t)).length;
    final png = File('assets/images/ambox_logo.png').readAsBytesSync();
    final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><rect width="9" height="9"/></svg>';
    expect((await buildShipmentCopy(data(logo: png), t)).length, greaterThan(plain + 5000));
    expect(await buildShipmentCopy(data(logo: Uint8List.fromList(svg.codeUnits)), t), isNotEmpty);
    for (final bad in ['not a picture', '<html>404</html>', '']) {
      expect(await buildShipmentCopy(data(logo: Uint8List.fromList(bad.codeUnits)), t), isNotEmpty);
    }
  });

  test('letters Helvetica lacks do not stop the print', () async {
    final d = ShipmentCopyData(
      letterhead: const Letterhead(name: 'Test Couriers'),
      shipmentNumber: '',
      trackingNumber: 'AWB123',
      packages: 1,
      senderName: 'Asha’s “Traders” – ₹',
      receiverName: 'रवी कुमार',
      remarks: 'नाजूक',
    );
    expect(await buildShipmentCopy(d, await theme()), isNotEmpty);
  });

  testWidgets('shipment copy downloads the company logo without sending the token elsewhere', (t) async {
    final asked = <String, bool>{};
    final c = await pumpSignedInApp(t, (r) async {
      asked[r.uri.toString()] = r.headers.containsKey('Authorization');
      return switch (r.path) {
        '/api/v1/shipments/shp-1' => (
          status: 200,
          body: ok({'id': 'shp-1', 'shipmentNumber': 'DKT-9001', 'trackingNumber': 'AWB123', 'status': 'BOOKED'}),
        ),
        '/api/v1/company-profile' => (
          status: 200,
          body: ok({'companyName': 'Test Couriers', 'logo': 'https://files.test/logo.png'}),
        ),
        _ => (status: 200, body: ok(null)),
      };
    });
    final bytes = await t.runAsync(() => c.read(documentServiceProvider).shipmentCopy('shp-1'));
    expect(String.fromCharCodes(bytes!.take(4)), '%PDF');
    expect(asked['https://files.test/logo.png'], isFalse);
    expect(asked['https://api.test/api/v1/company-profile'], isTrue);
  });

  testWidgets('labels carry the company logo; without one they still print', (t) async {
    var logoFound = true;
    final asked = <String, bool>{};
    final png = File('assets/images/ambox_logo.png').readAsBytesSync();
    final c = await pumpSignedInApp(t, (r) async {
      asked[r.uri.toString()] = r.headers.containsKey('Authorization');
      return switch (r.path) {
        '/api/v1/shipments/shp-1' => (
          status: 200,
          body: ok({'id': 'shp-1', 'shipmentNumber': 'DKT-9001', 'trackingNumber': 'AWB123', 'status': 'BOOKED'}),
        ),
        '/api/v1/company-profile' => (
          status: 200,
          body: ok({'companyName': 'Test Couriers', 'logo': 'https://files.test/logo.png'}),
        ),
        'https://files.test/logo.png' => logoFound ? (status: 200, body: png) : (status: 404, body: null),
        _ => (status: 200, body: ok(null)),
      };
    });
    Future<bool> hasLogo() async => RegExp(r'/Subtype\s*/Image').hasMatch(
      String.fromCharCodes(
        (await t.runAsync(() => c.read(documentServiceProvider).label('shp-1', size: LabelSize.thermal72x60)))!,
      ),
    );
    expect(await hasLogo(), isTrue);
    expect(asked['https://files.test/logo.png'], isFalse, reason: 'the token stays with our server');
    logoFound = false;
    expect(await hasLogo(), isFalse);
  });

  testWidgets('shipment page shows the receiver phone, never the sender phone', (t) async {
    final c = await pumpSignedInApp(t, (r) async {
      if (r.path == '/api/v1/shipments/shp-1') {
        return (
          status: 200,
          body: ok({
            'id': 'shp-1',
            'shipmentNumber': 'DKT-9001',
            'trackingNumber': 'AWB123',
            'status': 'BOOKED',
            'senderName': 'Asha Traders',
            'senderContact': '9876543210',
            'receiverName': 'Ravi Kumar',
            'receiverContact': '9123456780',
          }),
        );
      }
      return (status: 200, body: ok(null));
    });
    unawaited(c.read(routerProvider).push('/shipments/shp-1'));
    await t.pumpAndSettle();
    var receiver = false, sender = false;
    for (var i = 0; i < 6; i++) {
      expect(find.textContaining('9876543210'), findsNothing);
      receiver |= find.text('9123456780').evaluate().isNotEmpty;
      sender |= find.text('Asha Traders').evaluate().isNotEmpty;
      await t.drag(find.byType(Scrollable).last, const Offset(0, -300));
      await t.pumpAndSettle();
    }
    expect((sender, receiver), (true, true));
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
