import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:branch_ops/features/documents/pdf_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
  late pw.ThemeData theme;
  setUpAll(() {
    ByteData font(String f) => ByteData.view(File('assets/fonts/$f').readAsBytesSync().buffer);
    theme = pdfTheme(font('Roboto-Regular.ttf'), font('Roboto-Bold.ttf'));
  });

  const letterhead = Letterhead(name: 'Test Couriers', address: '1 Main Road, Pune', gstNumber: '27ABCDE1234F1Z5');

  bool isPdf(Uint8List b) => String.fromCharCodes(b.take(5)) == '%PDF-';
  int pages(Uint8List b) => RegExp(r'/Type\s*/Page[^s]').allMatches(String.fromCharCodes(b)).length;

  group('choosing labels', () {
    const d = LabelData(companyName: 'T', trackingNumber: 'AL1', shipmentNumber: 'PUN-1', packages: 20);

    test('A4 puts 8 labels on a sheet', () async {
      expect(pages(await buildLabels(d, theme, size: LabelSize.a4)), 3);
      expect(pages(await buildLabels(d, theme, size: LabelSize.a4, only: [18, 19, 20])), 1);
    });

    test('only the chosen labels are made; numbers outside the shipment are left out', () async {
      for (final size in LabelSize.values.where((s) => s != LabelSize.a4)) {
        expect(pages(await buildLabels(d, theme, size: size)), 20);
        expect(pages(await buildLabels(d, theme, size: size, only: [18, 19, 20, 21])), 3);
      }
    });
  });

  group('labels for many shipments', () {
    LabelData ship(String no, int packages, {Uint8List? logo}) =>
        LabelData(companyName: 'T', trackingNumber: 'AL$no', shipmentNumber: 'PUN-$no', packages: packages, logo: logo);
    final three = [ship('1', 3), ship('2', 3), ship('3', 3)];

    test('label order: shipment by shipment, package by package', () {
      expect(
        [
          for (final (d, n) in labelSlots([ship('1', 2), ship('2', 1), ship('3', 3)])) '${d.shipmentNumber}/$n',
        ],
        ['PUN-1/1', 'PUN-1/2', 'PUN-2/1', 'PUN-3/1', 'PUN-3/2', 'PUN-3/3'],
      );
      expect(labelSlots(const []), isEmpty);
    });

    test('A4 fills 8 a sheet across shipments, with no blank slots between them', () async {
      // 9 labels: 2 sheets, not one sheet per shipment.
      expect(pages(await buildLabelsMany(three, theme, size: LabelSize.a4)), 2);
      expect(pages(await buildLabelsMany([ship('1', 5), ship('2', 3)], theme, size: LabelSize.a4)), 1);
      expect(pages(await buildLabelsMany([ship('1', 8), ship('2', 1)], theme, size: LabelSize.a4)), 2);
    });

    test('stickers and 4x6: one page per label of every shipment', () async {
      for (final size in LabelSize.values.where((s) => s != LabelSize.a4)) {
        expect(pages(await buildLabelsMany(three, theme, size: size)), 9, reason: size.title);
      }
    });

    test('one shipment prints the same as the single-shipment builder', () async {
      for (final size in LabelSize.values) {
        expect(
          pages(await buildLabelsMany([ship('1', 20)], theme, size: size)),
          pages(await buildLabels(ship('1', 20), theme, size: size)),
        );
      }
    });

    test('the company logo is stored once for every shipment', () async {
      int images(Uint8List b) => RegExp(r'/Subtype\s*/Image').allMatches(String.fromCharCodes(b)).length;
      final logo = img.encodeJpg(img.Image(width: 60, height: 40)..clear(img.ColorRgb8(130, 10, 20)));
      final one = await buildLabelsMany([ship('1', 1, logo: logo)], theme, size: LabelSize.a4);
      final many = await buildLabelsMany(
        [ship('1', 2, logo: logo), ship('2', 2, logo: Uint8List.fromList(logo))],
        theme,
        size: LabelSize.a4,
      );
      expect(images(one), greaterThan(0));
      expect(images(many), images(one));
    });
  });

  test('package id matches the web label scheme', () {
    expect(packageId('AL10041', 2), 'AL10041-002');
  });

  test('one label page per package', () async {
    final pdf = await buildLabels(
      const LabelData(
        companyName: 'Test Couriers',
        trackingNumber: 'AL10041',
        shipmentNumber: 'PUN-1',
        packages: 3,
        receiverName: 'Sai Medicals',
        toLabel: 'Satara',
        weight: 12.5,
        paymentMode: 'To Pay',
      ),
      theme,
    );
    expect(isPdf(pdf), isTrue);
    expect(pages(pdf), 3);
  });

  for (final (size, height) in [
    (LabelSize.thermal72x50, 50),
    (LabelSize.thermal72x60, 60),
    (LabelSize.thermal75x75, 75),
  ]) {
    test('${size.title} thermal labels: one sticker-sized page per package, long address still fits', () async {
      final pdf = await buildLabels(
        LabelData(
          companyName: 'Amazing Logistics Private Limited',
          trackingNumber: '26120000059',
          shipmentNumber: 'BR01-000026',
          packages: 3,
          bookingDate: DateTime(2026, 12, 21),
          receiverName: 'Diya Desai Enterprises and Sons Wholesale',
          receiverContact: '9114749731',
          receiverAddress:
              'Shop 12, Ganesh Market, Near Old Bus Stand, Main Road, Latur, Maharashtra, '
              'opposite the big temple with the long name that goes on and on',
          senderName: 'Sai Gupta',
          fromLabel: 'Pune Hub, Pune',
          toLabel: 'Latur Branch 03, Latur',
          toPincode: '413512',
          weight: 34.998,
          paymentMode: 'To Pay',
          serviceType: 'Surface Express',
        ),
        theme,
        size: size,
      );
      expect(isPdf(pdf), isTrue);
      expect(pages(pdf), 3);
      final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)').firstMatch(String.fromCharCodes(pdf))!;
      expect(double.parse(box[1]!), closeTo(72 * PdfPageFormat.mm, 0.5));
      expect(double.parse(box[2]!), closeTo(height * PdfPageFormat.mm, 0.5));
    });
  }

  group('company logo on labels', () {
    int images(Uint8List b) => RegExp(r'/Subtype\s*/Image').allMatches(String.fromCharCodes(b)).length;
    LabelData data(Uint8List? logo, {int packages = 3}) => LabelData(
      companyName: 'Test Couriers',
      trackingNumber: 'AL1',
      shipmentNumber: 'PUN-1',
      packages: packages,
      logo: logo,
    );
    final logo = img.encodeJpg(img.Image(width: 60, height: 40)..clear(img.ColorRgb8(130, 10, 20)));

    for (final size in LabelSize.values) {
      test('${size.title}: drawn, and stored once for all packages', () async {
        final without = await buildLabels(data(null), theme, size: size);
        final withLogo = await buildLabels(data(logo), theme, size: size);
        final one = await buildLabels(data(logo, packages: 1), theme, size: size);
        expect(images(without), 0);
        expect(images(one), greaterThan(0));
        expect(images(withLogo), images(one));
        expect(pages(withLogo), size == LabelSize.a4 ? 1 : 3);
      });

      test('${size.title}: a logo that cannot be read still prints the label', () async {
        final pdf = await buildLabels(data(Uint8List.fromList([1, 2, 3])), theme, size: size);
        expect(pages(pdf), size == LabelSize.a4 ? 1 : 3);
        expect(images(pdf), 0);
      });
    }

    for (final size in [LabelSize.thermal72x50, LabelSize.thermal72x60, LabelSize.thermal75x75]) {
      test('${size.title}: the phone still prints under the taller header and a long address', () async {
        // Words drawn on the page: each is one TJ operator in the page's (deflated) content.
        Future<int> words(String phone) async {
          final pdf = await buildLabels(
            LabelData(
              companyName: 'Amazing Logistics Private Limited',
              trackingNumber: '26120000059',
              shipmentNumber: 'BR01-000026',
              packages: 1,
              receiverName: 'Diya Desai Enterprises',
              // On 72×50 the phone leads the address text, so a long address would hide the difference.
              receiverAddress: size == LabelSize.thermal72x50
                  ? null
                  : 'Shop 12, Ganesh Market, Near Old Bus Stand, Main Road, Latur, Maharashtra, ' * 3,
              receiverContact: phone,
              senderName: 'Sai Gupta',
              toLabel: 'Chhatrapati Sambhajinagar Main Branch 03, Chhatrapati Sambhajinagar',
              toPincode: '413512',
              logo: logo,
            ),
            theme,
            size: size,
          );
          final text = latin1.decode(pdf);
          var n = 0;
          for (final m in RegExp(r'stream\r?\n').allMatches(text)) {
            if (text.substring(m.start - 3, m.start) == 'end') continue;
            try {
              final body = zlib.decode(pdf.sublist(m.end, text.indexOf('endstream', m.end)));
              n += RegExp(r'\bTJ\b').allMatches(latin1.decode(body)).length;
            } catch (_) {} // not deflated
          }
          return n;
        }

        final one = await words('9114749731');
        expect(one, greaterThan(10));
        expect(await words('9114749731 / 9114749732'), one + 2);
      });
    }

    test('sticker logo: blank border cut off, every colour solid black, paper white', () {
      final src = img.Image(width: 100, height: 60)..clear(img.ColorRgb8(255, 255, 255));
      img.fillRect(src, x1: 20, y1: 10, x2: 39, y2: 29, color: img.ColorRgb8(192, 138, 48)); // gold
      img.fillRect(src, x1: 60, y1: 10, x2: 79, y2: 29, color: img.ColorRgb8(130, 10, 20)); // maroon
      final out = img.decodePng(labelLogo(img.encodePng(src), ink: true)!)!;
      expect((out.width, out.height), (60, 20));
      num luma(int x) => out.getPixel(x, 10).luminance;
      expect(luma(10), 0, reason: 'gold would print white on a thermal head');
      expect(luma(50), 0);
      expect(luma(30), 255);
    });

    test('a transparent logo sits on white paper', () {
      final src = img.Image(width: 30, height: 10, numChannels: 4);
      img.fillRect(src, x1: 0, y1: 0, x2: 9, y2: 9, color: img.ColorRgba8(130, 10, 20, 255));
      img.fillRect(src, x1: 20, y1: 0, x2: 29, y2: 9, color: img.ColorRgba8(130, 10, 20, 255));
      final out = img.decodePng(labelLogo(img.encodePng(src), ink: false)!)!;
      expect(out.getPixel(15, 5).luminance, 255);
      expect(out.getPixel(5, 5).r, 130, reason: 'colour kept on the 4x6 label');
    });

    test('a blank or unreadable logo is left out', () {
      final blank = img.Image(width: 10, height: 10)..clear(img.ColorRgb8(255, 255, 255));
      expect(labelLogo(img.encodePng(blank), ink: true), isNull);
      expect(labelLogo(Uint8List.fromList([9, 9]), ink: true), isNull);
    });
  });

  test('4x6 stays the default label size', () async {
    final pdf = await buildLabels(
      const LabelData(companyName: 'T', trackingNumber: 'AL1', shipmentNumber: 'PUN-1', packages: 1),
      theme,
    );
    final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)').firstMatch(String.fromCharCodes(pdf))!;
    expect(double.parse(box[1]!), closeTo(4 * PdfPageFormat.inch, 0.5));
    expect(double.parse(box[2]!), closeTo(6 * PdfPageFormat.inch, 0.5));
  });

  test('label prints the shipment no. and booking date, never the AWB as text', () {
    final d = LabelData(
      companyName: 'Test Couriers',
      trackingNumber: 'AL10041',
      shipmentNumber: 'PUN-000020',
      packages: 3,
      bookingDate: DateTime(2026, 10, 2),
      receiverName: 'Sai Medicals',
      toLabel: 'Satara',
    );
    final texts = labelTexts(d, 2);
    expect(texts, contains('PUN-000020'));
    expect(texts, contains('02-10-2026'));
    expect(texts, contains('2/3'));
    for (final t in texts) {
      expect(t, isNot(contains('AL10041')));
    }
    expect(labelBarcode(d, 2), 'PUN-000020-002', reason: 'the barcode holds the shipment no. too');
  });

  test('label date is dd-mm-yyyy, a dash when unknown', () {
    expect(labelDate(DateTime(2026, 1, 9)), '09-01-2026');
    expect(labelDate(null), '—');
  });

  test('manifest, THC, DRS and POD render', () async {
    const rows = [
      SheetRow(
        shipmentNumber: 'PUN-1',
        trackingNumber: 'AL1',
        consignee: 'A',
        packages: 2,
        weight: 10,
        toPayAmount: 250,
      ),
      SheetRow(shipmentNumber: 'PUN-2', trackingNumber: 'AL2', consignee: 'B', packages: 1, weight: 4.5),
    ];
    final sheet = await buildSheet(
      theme: theme,
      letterhead: letterhead,
      isThc: false,
      number: 'LS-1',
      fromLabel: 'Pune',
      toLabel: 'Hub',
      rows: rows,
      generatedBy: 'Tester',
    );
    final thc = await buildSheet(
      theme: theme,
      letterhead: letterhead,
      isThc: true,
      number: 'LS-1',
      fromLabel: 'Pune',
      toLabel: 'Hub',
      rows: rows,
      vehicle: 'MH12 AB 1234',
      driver: 'Driver',
      expenses: const {'Fuel': 500, 'Toll': null},
      generatedBy: 'Tester',
    );
    final drs = await buildDrs(
      theme: theme,
      letterhead: letterhead,
      number: 'DRS-1',
      branchLabel: 'Pune',
      partner: 'Partner',
      runDate: DateTime(2026, 10, 23),
      rows: const [DrsDocRow(shipmentNumber: 'PUN-1', trackingNumber: 'AL1', collectAmount: 1250)],
      generatedBy: 'Tester',
    );
    final pod = await buildPod(
      theme: theme,
      letterhead: letterhead,
      trackingNumber: 'AL1',
      shipmentNumber: 'PUN-1',
      status: 'DELIVERED',
      generatedBy: 'Tester',
    );
    for (final pdf in [sheet, thc, drs, pod]) {
      expect(isPdf(pdf), isTrue);
      expect(pages(pdf), greaterThanOrEqualTo(1));
    }
  });

  test('many shipments flow onto more pages', () async {
    final pdf = await buildSheet(
      theme: theme,
      letterhead: letterhead,
      isThc: false,
      number: 'LS-2',
      fromLabel: 'Pune',
      toLabel: 'Hub',
      rows: [
        for (var i = 0; i < 80; i++) SheetRow(shipmentNumber: 'PUN-$i', trackingNumber: 'AL$i', packages: 1, weight: 1),
      ],
      generatedBy: 'Tester',
    );
    expect(pages(pdf), greaterThan(1));
  });
}
