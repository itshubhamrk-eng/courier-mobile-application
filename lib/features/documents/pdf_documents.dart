import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/format.dart';

/// PDF layouts for the branch documents. Pure functions of server data:
/// nothing here calculates freight, totals owed or statuses beyond adding up
/// the rows it is given. Layout follows the web app's print views.

class Letterhead {
  const Letterhead({required this.name, this.address, this.gstNumber, this.mobile, this.website, this.logo});

  final String name;
  final String? address;
  final String? gstNumber;
  final String? mobile;
  final String? website;

  /// Company logo file (PNG, JPEG, WEBP or SVG), for the documents that show it.
  final Uint8List? logo;
}

final _date = DateFormat('dd/MM/yyyy');
final _dateTime = DateFormat('dd/MM/yyyy hh:mm a');
final _isoDate = DateFormat('yyyy-MM-dd');
final _money = NumberFormat('#,##,##0.00', 'en_IN');

String _d(DateTime? v) => v == null ? '—' : _date.format(v.toLocal());
String _dt(DateTime? v) => v == null ? '—' : _dateTime.format(v.toLocal());
String _m(num? v) => v == null ? '' : '₹${_money.format(v)}';
String _kg(num? v) => v == null ? '—' : '${v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} kg';

pw.ThemeData pdfTheme(ByteData regular, ByteData bold) =>
    pw.ThemeData.withFont(base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold));

pw.Widget _letterhead(Letterhead l, String title, String number) => pw.Container(
  decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
  // Not stretch: a stretched row has no height bound inside MultiPage.
  child: pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: pw.Padding(
          padding: const pw.EdgeInsets.all(8),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(l.name, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              if (l.address != null) pw.Text(l.address!, style: const pw.TextStyle(fontSize: 8)),
              pw.Text(
                [if (l.gstNumber != null) 'GSTIN ${l.gstNumber}', if (l.mobile != null) 'Ph ${l.mobile}'].join('   '),
                style: const pw.TextStyle(fontSize: 8),
              ),
            ],
          ),
        ),
      ),
      pw.Container(
        width: 170,
        padding: const pw.EdgeInsets.all(8),
        decoration: const pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(width: 0.8))),
        child: pw.Column(
          children: [
            pw.Text(title, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text(number, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: number, height: 22, drawText: false),
          ],
        ),
      ),
    ],
  ),
);

pw.Widget _meta(List<(String, String)> cells) => pw.Container(
  width: double.infinity,
  decoration: const pw.BoxDecoration(
    border: pw.Border(
      left: pw.BorderSide(width: 0.8),
      right: pw.BorderSide(width: 0.8),
      bottom: pw.BorderSide(width: 0.8),
    ),
  ),
  child: pw.Wrap(
    children: [
      for (final (k, v) in cells)
        pw.Container(
          width: 190,
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: pw.RichText(
            text: pw.TextSpan(
              children: [
                pw.TextSpan(
                  text: '$k: ',
                  style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
                ),
                pw.TextSpan(
                  text: v,
                  style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
    ],
  ),
);

pw.Widget _signatures(List<String> who) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: 36),
  child: pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
    children: [
      for (final w in who)
        pw.Column(
          children: [
            pw.Container(width: 140, height: 0.6, color: PdfColors.black),
            pw.SizedBox(height: 3),
            pw.Text(w, style: const pw.TextStyle(fontSize: 8)),
          ],
        ),
    ],
  ),
);

pw.Widget _footer(pw.Context c, String generatedBy) => pw.Row(
  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
  children: [
    pw.Text(
      'Generated ${_dt(DateTime.now())} by $generatedBy',
      style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
    ),
    pw.Text(
      'Page ${c.pageNumber} of ${c.pagesCount}',
      style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
    ),
  ],
);

// ------------------------------------------------------------------ labels

class LabelData {
  const LabelData({
    required this.companyName,
    required this.trackingNumber,
    required this.shipmentNumber,
    required this.packages,
    this.bookingDate,
    this.fromLabel,
    this.toLabel,
    this.toDistrict,
    this.toPincode,
    this.senderName,
    this.receiverName,
    this.receiverContact,
    this.receiverAddress,
    this.weight,
    this.paymentMode,
    this.serviceType,
    this.logo,
  });

  final String companyName;
  final String trackingNumber;
  final String shipmentNumber;
  final int packages;
  final DateTime? bookingDate;
  final String? fromLabel;
  final String? toLabel;

  /// Destination district, printed between city and pincode when it differs from the city.
  final String? toDistrict;
  final String? toPincode;
  final String? senderName;
  final String? receiverName;
  final String? receiverContact;
  final String? receiverAddress;
  final num? weight;
  final String? paymentMode;
  final String? serviceType;

  /// Company logo file (PNG, JPEG, WEBP or SVG); null prints the name alone.
  final Uint8List? logo;
}

/// [bytes] made ready for a label: on white paper with the blank border cut off, so it fills its
/// box. With [ink], everything not near white turns solid black: a thermal head prints a light
/// colour such as gold as nothing. Null when there is no picture to print.
Uint8List? labelLogo(Uint8List bytes, {required bool ink}) {
  img.Image? src;
  try {
    src = img.decodeImage(bytes);
  } catch (_) {
    return null;
  }
  if (src == null) return null;
  if (src.width > 800 || src.height > 800) {
    src = src.width >= src.height ? img.copyResize(src, width: 800) : img.copyResize(src, height: 800);
  }
  final out = img.Image(width: src.width, height: src.height);
  var left = src.width, top = src.height, right = -1, bottom = -1;
  for (final p in src) {
    final alpha = p.aNormalized;
    int flat(num c) => (c * alpha * 255 + 255 * (1 - alpha)).round();
    final (r, g, b) = (flat(p.rNormalized), flat(p.gNormalized), flat(p.bNormalized));
    final printed = (r * 299 + g * 587 + b * 114) / 1000 < 215;
    if (printed) {
      left = math.min(left, p.x);
      right = math.max(right, p.x);
      top = math.min(top, p.y);
      bottom = math.max(bottom, p.y);
    }
    if (ink) {
      final v = printed ? 0 : 255;
      out.setPixelRgb(p.x, p.y, v, v, v);
    } else {
      out.setPixelRgb(p.x, p.y, r, g, b);
    }
  }
  if (right < 0) return null;
  return img.encodePng(img.copyCrop(out, x: left, y: top, width: right - left + 1, height: bottom - top + 1));
}

/// Package id encoded in each label's barcode: `<shipment no>-001`, same scheme as the web label.
String packageId(String number, int n) => '$number-${n.toString().padLeft(3, '0')}';

final _labelDateFormat = DateFormat('dd-MM-yyyy');

/// Booking date as printed on a label (`02-10-2026`), like the web label.
String labelDate(DateTime? v) => v == null ? '—' : _labelDateFormat.format(v.toLocal());

int _labelCount(LabelData d) => d.packages < 1 ? 1 : d.packages;

/// What label [n]'s barcode encodes: the package id every scanner reads. Needs a server that
/// accepts the shipment no. there; labels printed before 2027 carry the AWB and still scan.
String labelBarcode(LabelData d, int n) => packageId(shipmentNo(d.shipmentNumber, d.trackingNumber), n);

/// What label [n] prints. Same layout as the web label: the shipment no. is the headline with
/// the booking date beside it; the AWB is never printed, and the barcode (drawn without a
/// human-readable line) holds the shipment no. too. No QR code.
typedef LabelText = ({
  String company,
  String service,
  String shipmentNo,
  String bookingDate,
  String destination,
  String pkg,
  List<String> to,
  List<String> from,
  String weight,
  String payment,
});

/// Label destination as `CITY - DISTRICT - PINCODE`: blank parts left out, and the district
/// left out when it is the city again.
String labelDestination(String? city, String? district, String? pincode) {
  String clean(String? v) => (v ?? '').trim().toUpperCase();
  final c = clean(city), dist = clean(district), pin = clean(pincode);
  return [c, if (dist != c) dist, pin].where((p) => p.isNotEmpty).join(' - ');
}

/// Font size that keeps a long destination on one line of the short labels: [base] up to
/// 22 letters, then smaller in step with the length, never under 5.5.
double destinationSize(String text, double base) =>
    text.length <= 22 ? base : (base * 22 / text.length).clamp(5.5, base);

LabelText labelText(LabelData d, int n) => (
  company: d.companyName,
  service: d.serviceType ?? '',
  shipmentNo: shipmentNo(d.shipmentNumber, d.trackingNumber),
  bookingDate: labelDate(d.bookingDate),
  destination: labelDestination(d.toLabel, d.toDistrict, d.toPincode),
  pkg: '$n/${_labelCount(d)}',
  to: [d.receiverName ?? '', ?d.receiverAddress, if (d.receiverContact != null) 'Ph ${d.receiverContact}'],
  from: [d.senderName ?? '', d.fromLabel ?? ''],
  weight: 'Wt ${_kg(d.weight)}',
  payment: d.paymentMode ?? '',
);

/// Every text printed on label [n], headings included.
List<String> labelTexts(LabelData d, int n) {
  final t = labelText(d, n);
  return [
    t.company, t.service, 'SHIPMENT NO.', t.shipmentNo, 'BOOKING DATE', t.bookingDate, 'DESTINATION', //
    t.destination, 'PKG', t.pkg, 'TO', ...t.to, 'FROM', ...t.from, t.weight, t.payment,
  ];
}

/// Label stock the app prints on.
enum LabelSize {
  /// 4×6 inch shipping label (A6-like), printed through the system print dialog.
  inch4x6('4 × 6 in'),

  /// A4 sheet with 8 labels (2 × 4) for an office printer, like the web label sheet.
  a4('A4, 8 per page'),

  /// 75×75 mm sticker on a 3-inch thermal label printer (DCode 4B-2043PB, DC MP30). The print head is
  /// 72 mm wide, so the page is the middle 72 mm of the sticker.
  thermal75x75('75 × 75 mm', roll: (widthMm: 72, heightMm: 75)),

  /// 72×60 mm sticker on the same printer.
  thermal72x60('72 × 60 mm', roll: (widthMm: 72, heightMm: 60)),

  /// 72×50 mm sticker on the same printer.
  thermal72x50('72 × 50 mm', roll: (widthMm: 72, heightMm: 50));

  const LabelSize(this.title, {this.roll});
  final String title;

  /// What a Bluetooth label printer prints per sticker; null for other stock.
  final ({int widthMm, int heightMm})? roll;
}

/// One label per package, on [size] stock. With [only], just those package numbers (1-based).
Future<Uint8List> buildLabels(LabelData d, pw.ThemeData theme, {LabelSize size = LabelSize.inch4x6, List<int>? only}) {
  final count = _labelCount(d);
  final numbers = only == null ? [for (var n = 1; n <= count; n++) n] : [...only.where((n) => n >= 1 && n <= count)];
  return _buildSlots(
    [for (final n in numbers) (d, n)],
    theme,
    size,
    'Label ${shipmentNo(d.shipmentNumber, d.trackingNumber)}',
  );
}

/// Every package label of every shipment in [shipments], as one PDF: shipment by shipment,
/// package by package. On A4 the sheets fill 8 at a time across shipments, with no blank slots.
Future<Uint8List> buildLabelsMany(
  List<LabelData> shipments,
  pw.ThemeData theme, {
  LabelSize size = LabelSize.inch4x6,
}) => _buildSlots(
  labelSlots(shipments),
  theme,
  size,
  shipments.length == 1
      ? 'Label ${shipmentNo(shipments.single.shipmentNumber, shipments.single.trackingNumber)}'
      : 'Labels (${shipments.length} shipments)',
);

/// The labels [buildLabelsMany] prints, in order: each shipment with its package number.
List<(LabelData, int)> labelSlots(List<LabelData> shipments) => [
  for (final d in shipments)
    for (var n = 1; n <= _labelCount(d); n++) (d, n),
];

Future<Uint8List> _buildSlots(List<(LabelData, int)> slots, pw.ThemeData theme, LabelSize size, String title) async {
  Future<Uint8List> build(pw.Widget? Function(LabelData) logoOf) {
    final doc = pw.Document(theme: theme, title: title);
    if (size == LabelSize.a4) {
      for (var i = 0; i < slots.length; i += _a4Labels) {
        doc.addPage(_a4Sheet(slots.sublist(i, math.min(i + _a4Labels, slots.length)), logoOf));
      }
    } else {
      for (final (d, n) in slots) {
        final logo = logoOf(d);
        doc.addPage(size.roll == null ? _label4x6(d, n, logo) : _stickerLabel(d, n, size, logo));
      }
    }
    return doc.save();
  }

  // One image per distinct logo file, so the PDF stores it once however many labels use it.
  final logos = <(Uint8List, pw.Widget?)>[];
  pw.Widget? logoOf(LabelData d) {
    final file = d.logo;
    if (file == null) return null;
    for (final (bytes, widget) in logos) {
      if (identical(bytes, file) || _sameBytes(bytes, file)) return widget;
    }
    final ready = _isSvg(file) ? file : labelLogo(file, ink: size.roll != null);
    final widget = ready == null ? null : _logoImage(ready);
    logos.add((file, widget));
    return widget;
  }

  try {
    return await build(logoOf);
  } catch (_) {
    // A logo the PDF cannot draw must not stop the print.
    return build((_) => null);
  }
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Top line of a label: a black bar with the company name, or, with a logo, the logo and name on
/// white (a dark logo would be lost on black).
pw.Widget _labelHeader(
  LabelText t,
  pw.Widget? logo, {
  required double logoHeight,
  required double logoWidth,
  required double nameSize,
  required double serviceSize,
  required pw.EdgeInsets padding,
  required double line,
}) {
  final color = logo == null ? PdfColors.white : PdfColors.black;
  pw.TextStyle bold(double pt) => pw.TextStyle(fontSize: pt, fontWeight: pw.FontWeight.bold, color: color);
  return pw.Container(
    padding: padding,
    decoration: logo == null
        ? const pw.BoxDecoration(color: PdfColors.black)
        : pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(width: line)),
          ),
    child: pw.Row(
      children: [
        if (logo != null) ...[
          pw.ConstrainedBox(
            constraints: pw.BoxConstraints(maxWidth: logoWidth, maxHeight: logoHeight),
            child: logo,
          ),
          pw.SizedBox(width: 5),
        ],
        pw.Expanded(
          child: pw.Text(
            t.company,
            maxLines: logo == null ? 1 : 2,
            overflow: pw.TextOverflow.clip,
            style: bold(nameSize),
          ),
        ),
        pw.SizedBox(width: 4),
        pw.Text(t.service, maxLines: 1, style: bold(serviceSize)),
      ],
    ),
  );
}

/// Thermal sticker: the 4×6 label's blocks, packed for a short wide page. The barcode keeps the
/// full width (scanners need the quiet zone). All text is black: a thermal head prints greys as
/// broken, faint letters. The taller 75×75 mm sticker gets larger type, more lines for the
/// destination and address, and From on a line of its own. The short 72×50 mm one puts TO beside
/// the name and the phone in front of the address.
pw.Page _stickerLabel(LabelData d, int n, LabelSize size, pw.Widget? logo) {
  final roll = size.roll!;
  return pw.Page(
    pageFormat: PdfPageFormat(
      roll.widthMm * PdfPageFormat.mm,
      roll.heightMm * PdfPageFormat.mm,
      marginAll: 2 * PdfPageFormat.mm,
    ),
    build: (_) => _stickerBody(d, n, logo, tall: roll.heightMm >= 75, short: roll.heightMm < 60),
  );
}

const _a4Labels = 8;

/// One A4 sheet of up to 8 labels, two across, from one or more shipments. The dashed lines
/// are where to cut.
pw.Page _a4Sheet(List<(LabelData, int)> slots, pw.Widget? Function(LabelData) logoOf) {
  pw.Widget cell(int i) => pw.Expanded(
    child: i >= slots.length
        ? pw.SizedBox()
        : pw.Container(
            padding: const pw.EdgeInsets.all(1.5 * PdfPageFormat.mm),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 0.5, color: PdfColors.grey600, style: pw.BorderStyle.dashed),
            ),
            child: _stickerBody(slots[i].$1, slots[i].$2, logoOf(slots[i].$1), tall: true, short: false),
          ),
  );
  return pw.Page(
    pageFormat: PdfPageFormat.a4.copyWith(
      marginLeft: 6 * PdfPageFormat.mm,
      marginRight: 6 * PdfPageFormat.mm,
      marginTop: 6 * PdfPageFormat.mm,
      marginBottom: 6 * PdfPageFormat.mm,
    ),
    build: (_) => pw.Column(
      children: [
        for (var i = 0; i < _a4Labels; i += 2)
          pw.Expanded(
            child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [cell(i), cell(i + 1)]),
          ),
      ],
    ),
  );
}

pw.Widget _stickerBody(LabelData d, int n, pw.Widget? logo, {required bool tall, required bool short}) {
  final t = labelText(d, n);
  double f(double pt) => tall ? pt * 1.2 : pt;
  pw.TextStyle bold(double pt) => pw.TextStyle(fontSize: f(pt), fontWeight: pw.FontWeight.bold);
  final small = pw.TextStyle(fontSize: f(5));
  final plain = pw.TextStyle(fontSize: f(6.5));
  pw.Widget field(String head, String value, pw.TextStyle style, {bool end = false, int lines = 1}) => pw.Column(
    crossAxisAlignment: end ? pw.CrossAxisAlignment.end : pw.CrossAxisAlignment.start,
    children: [
      pw.Text(head, style: small),
      pw.Text(value, style: style, maxLines: lines, overflow: pw.TextOverflow.clip),
    ],
  );
  final from = pw.Text(
    'FROM ${t.from.where((x) => x.isNotEmpty).join(' · ')}',
    maxLines: 1,
    overflow: pw.TextOverflow.clip,
    style: pw.TextStyle(fontSize: f(6)),
  );
  final phone = d.receiverContact == null ? null : 'Ph ${d.receiverContact}';
  final address = [if (short) ?phone, ?d.receiverAddress].join(' · ');
  const line = pw.BorderSide(width: 0.6);
  return pw.Container(
    decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.8)),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _labelHeader(
          t,
          logo,
          logoHeight: tall ? 26 : (short ? 16 : 21),
          logoWidth: 70,
          nameSize: f(8),
          serviceSize: f(6.5),
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          line: 0.6,
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 1),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Expanded(child: field('SHIPMENT NO.', t.shipmentNo, bold(12))),
              field('BOOKING DATE', t.bookingDate, bold(8), end: true),
            ],
          ),
        ),
        pw.Padding(
          // Side margins are the scanner's quiet zone.
          padding: const pw.EdgeInsets.fromLTRB(8, 1, 8, 2),
          child: pw.BarcodeWidget(
            barcode: pw.Barcode.code128(),
            data: labelBarcode(d, n),
            height: short ? 23 : (logo == null ? (tall ? 42 : 32) : (tall ? 30 : 26)),
            drawText: false,
          ),
        ),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: line, bottom: line),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Expanded(
                child: field(
                  'DESTINATION',
                  t.destination,
                  bold(tall ? 9 : destinationSize(t.destination, 9)),
                  lines: tall ? 2 : 1,
                ),
              ),
              pw.SizedBox(width: 4),
              field('PKG', t.pkg, bold(short ? 11 : 13), end: true),
            ],
          ),
        ),
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(4, 1.5, 4, 1),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (!short) pw.Text('TO', style: small),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    if (short) pw.Text('TO  ', style: small),
                    pw.Expanded(
                      child: pw.Text(
                        d.receiverName ?? '',
                        maxLines: 1,
                        overflow: pw.TextOverflow.clip,
                        style: bold(8.5),
                      ),
                    ),
                  ],
                ),
                // The address takes the room that is left, so a long one never pushes out the phone.
                if (address.isNotEmpty)
                  pw.Flexible(
                    child: pw.LayoutBuilder(
                      builder: (_, box) {
                        // Whole lines only: half a line of letters cannot be read.
                        final fit = (box!.maxHeight / (f(6.5) * 1.18)).floor();
                        final lines = math.min(fit, tall ? 3 : 2);
                        return lines < 1
                            ? pw.SizedBox()
                            : pw.Text(address, maxLines: lines, overflow: pw.TextOverflow.clip, style: plain);
                      },
                    ),
                  ),
                if (phone != null && !short) pw.Text(phone, maxLines: 1, style: plain),
              ],
            ),
          ),
        ),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
          decoration: const pw.BoxDecoration(border: pw.Border(top: line)),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              if (tall) from,
              pw.Row(
                children: [
                  pw.Expanded(child: tall ? pw.Text(t.weight, style: bold(7.5)) : from),
                  pw.SizedBox(width: 4),
                  if (!tall) ...[pw.Text(t.weight, style: bold(6.5)), pw.SizedBox(width: 4)],
                  pw.Text(t.payment, style: bold(7.5)),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 4×6 inch label, same layout as the web label.
pw.Page _label4x6(LabelData d, int n, pw.Widget? logo) {
  final t = labelText(d, n);
  const small = pw.TextStyle(fontSize: 7, color: PdfColors.grey700);
  return pw.Page(
    pageFormat: const PdfPageFormat(4 * PdfPageFormat.inch, 6 * PdfPageFormat.inch, marginAll: 10),
    build: (_) => pw.Container(
      decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.2)),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          _labelHeader(
            t,
            logo,
            logoHeight: 45,
            logoWidth: 130,
            nameSize: 11,
            serviceSize: 9,
            padding: const pw.EdgeInsets.all(6),
            line: 0.8,
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('SHIPMENT NO.', style: small),
                      pw.Text(t.shipmentNo, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('BOOKING DATE', style: small),
                    pw.Text(t.bookingDate, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
          pw.Padding(
            // Wider side margins keep a quiet zone so scanners read the bars reliably.
            padding: const pw.EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: labelBarcode(d, n),
              height: 70,
              drawText: false,
            ),
          ),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: const pw.BoxDecoration(
              border: pw.Border(top: pw.BorderSide(width: 0.8), bottom: pw.BorderSide(width: 0.8)),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('DESTINATION', style: small),
                      pw.Text(t.destination, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('PKG', style: small),
                    pw.Text(t.pkg, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.all(8),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('TO', style: small),
                for (final (i, line) in t.to.indexed)
                  pw.Text(
                    line,
                    maxLines: 3,
                    style: i == 0
                        ? pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)
                        : const pw.TextStyle(fontSize: 9),
                  ),
              ],
            ),
          ),
          pw.Divider(height: 1, thickness: 0.8),
          pw.Padding(
            padding: const pw.EdgeInsets.all(8),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('FROM', style: small),
                for (final line in t.from) pw.Text(line, style: const pw.TextStyle(fontSize: 9)),
              ],
            ),
          ),
          pw.Spacer(),
          pw.Container(
            padding: const pw.EdgeInsets.all(6),
            decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.8))),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(t.weight, style: const pw.TextStyle(fontSize: 9)),
                pw.Text(t.payment, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------------ loading sheet / THC

class SheetRow {
  const SheetRow({
    required this.shipmentNumber,
    required this.trackingNumber,
    this.consignor,
    this.consignee,
    this.fromCity,
    this.toCity,
    this.bookingDate,
    this.packages,
    this.weight,
    this.toPayAmount,
  });

  final String shipmentNumber;
  final String trackingNumber;
  final String? consignor;
  final String? consignee;
  final String? fromCity;
  final String? toCity;
  final DateTime? bookingDate;
  final int? packages;
  final num? weight;

  /// Freight to collect at destination (To-Pay modes only), from the server's net amount.
  final num? toPayAmount;
}

/// Loading sheet (no vehicle yet) or THC (vehicle, driver, trip expenses).
Future<Uint8List> buildSheet({
  required pw.ThemeData theme,
  required Letterhead letterhead,
  required bool isThc,
  required String number,
  required String fromLabel,
  required String toLabel,
  required List<SheetRow> rows,
  required String generatedBy,
  DateTime? createdAt,
  DateTime? dispatchedAt,
  String? vehicle,
  String? driver,
  Map<String, num?> expenses = const {},
}) {
  final doc = pw.Document(theme: theme, title: '${isThc ? 'Manifest Finalize' : 'Manifest'} $number');
  final totalPkg = rows.fold<int>(0, (s, r) => s + (r.packages ?? 0));
  final totalKg = rows.fold<num>(0, (s, r) => s + (r.weight ?? 0));
  final totalToPay = rows.fold<num>(0, (s, r) => s + (r.toPayAmount ?? 0));
  const headers = ['SR', 'SHIPMENT NO.', 'CONSIGNOR', 'CONSIGNEE', 'FROM', 'TO', 'BOOKED', 'QTY', 'WEIGHT', 'TO PAY'];

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape.copyWith(marginLeft: 24, marginRight: 24, marginTop: 24, marginBottom: 24),
      footer: (c) => _footer(c, generatedBy),
      build: (_) => [
        _letterhead(letterhead, isThc ? 'MANIFEST FINALIZE' : 'MANIFEST', number),
        _meta([
          ('From', fromLabel),
          ('To', toLabel),
          ('Created', _dt(createdAt)),
          if (isThc) ('Dispatched', _dt(dispatchedAt)),
          if (isThc) ('Vehicle', vehicle ?? '—'),
          if (isThc) ('Driver', driver ?? '—'),
          for (final e in expenses.entries)
            if (e.value != null) (e.key, _m(e.value)),
        ]),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: [
            for (var i = 0; i < rows.length; i++)
              [
                '${i + 1}',
                shipmentNo(rows[i].shipmentNumber, rows[i].trackingNumber),
                rows[i].consignor ?? '',
                rows[i].consignee ?? '',
                rows[i].fromCity ?? '',
                rows[i].toCity ?? '',
                _d(rows[i].bookingDate),
                '${rows[i].packages ?? ''}',
                _kg(rows[i].weight),
                _m(rows[i].toPayAmount),
              ],
            ['', '', '', '', '', '', '', 'TOTAL', '$totalPkg', _kg(totalKg), totalToPay == 0 ? '' : _m(totalToPay)],
          ],
          headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 8),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          cellAlignments: {
            0: pw.Alignment.center,
            8: pw.Alignment.centerRight,
            9: pw.Alignment.centerRight,
            10: pw.Alignment.centerRight,
          },
          border: pw.TableBorder.all(width: 0.5),
        ),
        _signatures(isThc ? ['Loaded by', 'Driver', 'Branch manager'] : ['Loaded by', 'Checked by']),
      ],
    ),
  );
  return doc.save();
}

// ------------------------------------------------------------------ DRS

class DrsDocRow {
  const DrsDocRow({
    required this.shipmentNumber,
    required this.trackingNumber,
    this.receiver,
    this.contact,
    this.address,
    this.payment,
    this.collectAmount,
  });

  final String shipmentNumber;
  final String trackingNumber;
  final String? receiver;
  final String? contact;
  final String? address;
  final String? payment;

  /// Amount to collect (COD / To-Pay), from the server's net amount; null when prepaid.
  final num? collectAmount;
}

Future<Uint8List> buildDrs({
  required pw.ThemeData theme,
  required Letterhead letterhead,
  required String number,
  required String branchLabel,
  required String partner,
  required DateTime runDate,
  required List<DrsDocRow> rows,
  required String generatedBy,
}) {
  final doc = pw.Document(theme: theme, title: 'DRS $number');
  final collect = rows.fold<num>(0, (s, r) => s + (r.collectAmount ?? 0));
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape.copyWith(marginLeft: 24, marginRight: 24, marginTop: 24, marginBottom: 24),
      footer: (c) => _footer(c, generatedBy),
      build: (_) => [
        _letterhead(letterhead, 'DELIVERY RUN SHEET', number),
        _meta([
          ('Branch', branchLabel),
          ('Delivery partner', partner),
          ('Run date', _d(runDate)),
          ('Shipments', '${rows.length}'),
          ('To collect', _m(collect)),
        ]),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: const [
            'SR',
            'SHIPMENT NO.',
            'RECEIVER',
            'CONTACT',
            'ADDRESS',
            'PAYMENT',
            'COLLECT',
            'RECEIVER SIGN',
            'STAMP',
          ],
          data: [
            for (var i = 0; i < rows.length; i++)
              [
                '${i + 1}',
                shipmentNo(rows[i].shipmentNumber, rows[i].trackingNumber),
                rows[i].receiver ?? '',
                rows[i].contact ?? '',
                rows[i].address ?? '',
                rows[i].payment ?? '',
                _m(rows[i].collectAmount),
                '',
                '',
              ],
          ],
          headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 8),
          cellHeight: 30,
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          columnWidths: {
            5: const pw.FlexColumnWidth(2.2),
            8: const pw.FixedColumnWidth(80),
            9: const pw.FixedColumnWidth(60),
          },
          cellAlignments: {0: pw.Alignment.center, 7: pw.Alignment.centerRight},
          border: pw.TableBorder.all(width: 0.5),
        ),
        _signatures(['Delivery partner', 'Branch manager']),
      ],
    ),
  );
  return doc.save();
}

// ------------------------------------------------------------------ POD

Future<Uint8List> buildPod({
  required pw.ThemeData theme,
  required Letterhead letterhead,
  required String trackingNumber,
  required String shipmentNumber,
  required String status,
  required String generatedBy,
  String? receiverName,
  String? receiverAddress,
  DateTime? deliveredAt,
  String? podStatus,
  String? drsNumber,
  Uint8List? photo,
  Uint8List? signature,
}) {
  final doc = pw.Document(theme: theme, title: 'POD ${shipmentNo(shipmentNumber, trackingNumber)}');
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 28, marginRight: 28, marginTop: 28, marginBottom: 28),
      build: (c) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          _letterhead(letterhead, 'PROOF OF DELIVERY', shipmentNo(shipmentNumber, trackingNumber)),
          _meta([
            ('Shipment no.', shipmentNo(shipmentNumber, trackingNumber)),
            ('Status', status.replaceAll('_', ' ')),
            ('Delivered', _dt(deliveredAt)),
            ('Received by', receiverName ?? '—'),
            if (drsNumber != null) ('DRS', drsNumber),
            if (podStatus != null) ('POD review', podStatus),
          ]),
          if (receiverAddress != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6),
              child: pw.Text('Address: $receiverAddress', style: const pw.TextStyle(fontSize: 9)),
            ),
          pw.SizedBox(height: 12),
          if (photo != null)
            pw.Expanded(
              child: pw.Center(child: pw.Image(pw.MemoryImage(photo), fit: pw.BoxFit.contain)),
            )
          else
            pw.Text(
              'POD photo not available on this device.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
          if (signature != null) ...[
            pw.SizedBox(height: 8),
            pw.Text('Receiver signature', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
            pw.Image(pw.MemoryImage(signature), height: 70),
          ],
          pw.Spacer(),
          _footer(c, generatedBy),
        ],
      ),
    ),
  );
  return doc.save();
}

/// Wallet transaction receipt: same fields as the web app's receipt, plus a QR of the
/// transaction number so a scan finds it.
Future<Uint8List> buildWalletReceipt({
  required pw.ThemeData theme,
  required Letterhead letterhead,
  required String transactionNo,
  required bool credit,
  required num amount,
  required String reason,
  required List<(String, String)> rows,
}) {
  final accent = credit ? PdfColor.fromInt(0xFF16A34A) : PdfColor.fromInt(0xFFDC2626);
  final doc = pw.Document(theme: theme, title: 'Receipt $transactionNo');
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a5.copyWith(marginLeft: 24, marginRight: 24, marginTop: 24, marginBottom: 24),
      build: (c) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              gradient: pw.LinearGradient(colors: [PdfColor.fromInt(0xFFD61F45), PdfColor.fromInt(0xFFB3123A)]),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  letterhead.name,
                  style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                ),
                if (letterhead.address != null)
                  pw.Text(letterhead.address!, style: const pw.TextStyle(fontSize: 8, color: PdfColors.white)),
                if (letterhead.gstNumber != null || letterhead.mobile != null)
                  pw.Text(
                    [
                      if (letterhead.gstNumber != null) 'GSTIN: ${letterhead.gstNumber}',
                      if (letterhead.mobile != null) 'Ph: ${letterhead.mobile}',
                    ].join('  |  '),
                    style: const pw.TextStyle(fontSize: 8, color: PdfColors.white),
                  ),
                pw.SizedBox(height: 6),
                pw.Text(
                  'WALLET TRANSACTION RECEIPT',
                  style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey300, letterSpacing: 1),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Center(
            child: pw.Text(
              '${credit ? '+' : '-'}${_m(amount)}',
              style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold, color: accent),
            ),
          ),
          pw.Center(
            child: pw.Text(reason.toUpperCase(), style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          ),
          pw.SizedBox(height: 12),
          for (final (k, v) in rows)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 5),
              decoration: const pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey200, width: 0.6)),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    child: pw.Text(k, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
                  ),
                  pw.Expanded(
                    child: pw.Text(
                      v,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          pw.SizedBox(height: 14),
          pw.Center(
            child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: transactionNo, width: 80, height: 80),
          ),
          pw.Center(
            child: pw.Text(transactionNo, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          ),
          pw.Spacer(),
          pw.Center(
            child: pw.Text(
              'This is a system-generated receipt. Generated ${_dt(DateTime.now())}.',
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey500),
            ),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}

// ------------------------------------------------------------ shipment copy

class ShipmentCopyData {
  const ShipmentCopyData({
    required this.letterhead,
    required this.shipmentNumber,
    required this.trackingNumber,
    required this.packages,
    this.bookingDate,
    this.fromLabel,
    this.toLabel,
    this.senderName,
    this.senderAddress,
    this.receiverName,
    this.receiverAddress,
    this.receiverContact,
    this.actualWeight,
    this.chargeableWeight,
    this.volumetricWeight,
    this.length,
    this.width,
    this.height,
    this.invoiceValue,
    this.declaredValue,
    this.payment = const CopyPayment(''),
    this.totalCharges,
    this.gst,
    this.netTotal,
    this.remarks,
    this.bookedBy,
  });

  final Letterhead letterhead;
  final String shipmentNumber;
  final String trackingNumber;
  final int packages;
  final DateTime? bookingDate;
  final String? fromLabel;
  final String? toLabel;
  final String? senderName;
  final String? senderAddress;
  final String? receiverName;
  final String? receiverAddress;
  final String? receiverContact;
  final num? actualWeight;
  final num? chargeableWeight;

  /// As the server worked it out (the customer's CFT, or the standard divisor).
  final num? volumetricWeight;

  /// Single-package shipments only, as on the web copy.
  final num? length;
  final num? width;
  final num? height;
  final num? invoiceValue;
  final num? declaredValue;
  final CopyPayment payment;
  final num? totalCharges;
  final num? gst;
  final num? netTotal;
  final String? remarks;
  final String? bookedBy;
}

/// How the copy shows the payment mode: the web copy's rules, applied to the same
/// `Name (CODE)` label.
class CopyPayment {
  const CopyPayment(this.text, {this.billedLater = false});

  factory CopyPayment.fromLabel(String label) {
    final l = label.toUpperCase();
    final text = l.contains('TO_PAY') || l.contains('TO PAY')
        ? 'TO PAY'
        : l.contains('PAID')
        ? 'PAID'
        : l.contains('CREDIT') || l.contains('TBB')
        ? 'CREDIT'
        : '';
    return CopyPayment(text, billedLater: l.endsWith('(TBB)') || l == 'TBB' || l.contains('TO BE BILLED'));
  }

  /// PAID, TO PAY or CREDIT; empty for any other mode.
  final String text;

  /// To Be Billed customers: no amounts are printed on any copy.
  final bool billedLater;

  bool get toPay => text == 'TO PAY';

  /// A PAID shipment's POD copy goes to the receiver, so it carries no amounts.
  bool hidesAmounts(String copy) => text == 'PAID' && copy == 'POD COPY';
}

/// Copies printed for each shipment, as on the web "Shipment Copy".
const shipmentCopyLabels = ['CUSTOMER COPY', 'POD COPY', 'OFFICE COPY'];

/// The web "Shipment Copy" (`shipment-copy-print.util.ts`), line for line: customer, POD and
/// office copies stacked on one A4 page, cut along the dashed lines.
Future<Uint8List> buildShipmentCopy(ShipmentCopyData d, pw.ThemeData theme) async {
  try {
    return await _shipmentCopy(d, theme, _logo(d.letterhead));
  } catch (_) {
    // A logo the PDF cannot draw must not stop the print: use the company name instead.
    if (d.letterhead.logo == null) rethrow;
    return _shipmentCopy(d, theme, null);
  }
}

pw.Widget? _logo(Letterhead l) => l.logo == null ? null : _logoImage(l.logo!);

bool _isSvg(Uint8List bytes) => String.fromCharCodes(bytes.take(300)).trimLeft().startsWith('<');

pw.Widget _logoImage(Uint8List bytes) =>
    _isSvg(bytes) ? pw.SvgImage(svg: utf8.decode(bytes)) : pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain);

Future<Uint8List> _shipmentCopy(ShipmentCopyData d, pw.ThemeData theme, pw.Widget? logo) {
  // Arial on the web; Helvetica has the same letter widths, so lines break in the same places.
  // The app's font fills in letters Helvetica lacks.
  final font = pw.ThemeData.withFont(
    base: pw.Font.helvetica(),
    bold: pw.Font.helveticaBold(),
    fontFallback: [?theme.defaultTextStyle.fontNormal],
  );
  final doc = pw.Document(theme: font, title: 'Shipment Copy ${shipmentNo(d.shipmentNumber, d.trackingNumber)}');
  const margin = 6 * PdfPageFormat.mm;
  const slot = 94 * PdfPageFormat.mm;
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4.copyWith(
        marginLeft: margin,
        marginRight: margin,
        marginTop: margin,
        marginBottom: margin,
      ),
      build: (_) => pw.Column(
        children: [
          for (final label in shipmentCopyLabels)
            pw.Container(
              height: slot,
              decoration: label == shipmentCopyLabels.last
                  ? null
                  : const pw.BoxDecoration(
                      border: pw.Border(
                        bottom: pw.BorderSide(width: 0.75, style: pw.BorderStyle(pattern: [2.2, 2.2])),
                      ),
                    ),
              child: _copySlot(d, label, logo),
            ),
        ],
      ),
    ),
  );
  return doc.save();
}

/// One copy. Positions are points from the slot's top left corner, measured on the web print.
pw.Widget _copySlot(ShipmentCopyData d, String label, pw.Widget? logo) {
  const right = 561.3, bottom = 263.9;
  const grey = PdfColor.fromInt(0xffe6e6e6);
  const thin = 0.75, thick = 1.5;
  final l = d.letterhead;
  final number = shipmentNo(d.shipmentNumber, d.trackingNumber);
  String n2(num? v) => (v ?? 0).toStringAsFixed(2);
  String amount(num? v) => v == null || v == 0 ? '' : n2(v);
  String size(num? v) => v == null ? '' : (v % 1 == 0 ? '${v.toInt()}' : '$v');
  final credit = d.payment.billedLater;
  final hidden = d.payment.hidesAmounts(label);

  pw.TextStyle style(double px, bool bold) =>
      pw.TextStyle(fontSize: px * 0.75, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal);
  pw.Widget at(double x, double y, double w, double h, pw.Widget child) => pw.Positioned(
    left: x,
    top: y,
    child: pw.SizedBox(width: w, height: h, child: child),
  );
  pw.Widget rule(double x, double y, double w, double h, [PdfColor color = PdfColors.black]) =>
      at(x, y, w, h, pw.Container(color: color));
  pw.Widget across(double x, double x2, double y, [double t = thin]) => rule(x, y, x2 - x, t);
  pw.Widget down(double x, double y, double y2, [double t = thin]) => rule(x, y, t, y2 - y);
  // [px] is the web's CSS font size. One line of text whose top is at [y].
  pw.Widget text(double x, double y, String s, {double px = 7.4, bool bold = false, double? w}) => at(
    x,
    y,
    w ?? right - x,
    px * 1.1,
    pw.Text(s, maxLines: 1, overflow: pw.TextOverflow.clip, style: style(px, bold)),
  );
  // Text in the middle of a box.
  pw.Widget cell(
    double x,
    double y,
    double x2,
    double y2,
    String s, {
    double px = 7.6,
    bool bold = true,
    int lines = 1,
    pw.Alignment to = pw.Alignment.center,
  }) => at(
    x,
    y,
    x2 - x,
    y2 - y,
    pw.Align(
      alignment: to,
      child: pw.Text(
        s,
        maxLines: lines,
        overflow: pw.TextOverflow.clip,
        textAlign: to == pw.Alignment.center ? pw.TextAlign.center : pw.TextAlign.left,
        style: style(px, bold),
      ),
    ),
  );
  // Grey heading with a line below it.
  List<pw.Widget> head(double x, double y, double x2, double y2, String s, {int lines = 1}) => [
    rule(x, y, x2 - x, y2 - y, grey),
    across(x, x2, y2 - thin),
    cell(x, y, x2, y2 - thin, s, lines: lines),
  ];
  pw.Widget meta(double x, double y, double x2, double y2, String s) =>
      cell(x + 2.8, y, x2, y2, s, to: pw.Alignment.centerLeft);
  // Shrinks rather than cuts a value too long for its box: a pincode must not go missing.
  pw.Widget value(double x, double y, double x2, double y2, String s) => at(
    x + 4.2,
    y,
    x2 - x - 4.2,
    y2 - y,
    pw.FittedBox(
      fit: pw.BoxFit.scaleDown,
      alignment: pw.Alignment.centerLeft,
      child: pw.SizedBox(
        width: x2 - x - 4.2,
        // An empty text has no size to scale.
        child: pw.Text(s.trim().isEmpty ? '—' : s, style: style(11, true)),
      ),
    ),
  );
  final from = d.fromLabel ?? '—', to = d.toLabel ?? '—';
  // Long branch names take height from the row above, as on the web.
  final mid = math.max(from.length, to.length) > 28 ? 18.0 : 32.5;
  List<pw.Widget> party(double x, double x2, String title, String? name, String? address, String? contact) => [
    rule(x, 64.8, x2 - x, 12, grey),
    across(x, x2, 76),
    text(x + 5.7, 67.3, title, px: 7.6, bold: true),
    at(
      x + 5.7,
      77.8,
      x2 - x - 11.4,
      28.2,
      pw.ClipRect(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(name ?? '', maxLines: 2, style: style(9.5, true)),
            pw.SizedBox(height: 0.9),
            pw.Text(
              [?address, if (contact != null) 'Mob : $contact'].join('\n'),
              maxLines: 3,
              overflow: pw.TextOverflow.clip,
              style: style(7, false),
            ),
          ],
        ),
      ),
    ),
  ];
  // A line's label followed by a blank to write on.
  List<pw.Widget> blank(double x, double y, String s, double from, double to, {bool bold = false, double px = 7.4}) => [
    text(x, y, s, px: px, bold: bold),
    across(from, to, y + 5.9),
  ];

  // The web's bar width for short numbers. Long ones shrink to leave the white space at both
  // ends that scanners need.
  final code = pw.Barcode.code128();
  final modules = 1 / code.make(number, width: 1, height: 1).map((e) => e.width).reduce(math.min);
  final barsWidth = math.min(modules * 1.467, 172 * modules / (modules + 20));

  final charges = credit
      ? const [('Total Charges', ''), ('GST', ''), ('Net Total', 'Credit Customer')]
      : [('Total Charges', amount(d.totalCharges)), ('GST', amount(d.gst)), ('Net Total', amount(d.netTotal))];
  const chargeRows = [(124.0, 146.5), (147.3, 169.0), (169.8, 194.5)];

  pw.Widget tick(double x) =>
      at(x, 183.1, 3.2, 3.2, pw.Container(decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.4))));

  return pw.Stack(
    children: [
      // Frame.
      across(0, right, 1.7),
      across(0, right, bottom - thin),
      down(0, 1.7, bottom),
      down(right - thin, 1.7, bottom),

      // Logo | company | consignment, date, from, destination.
      at(
        2.3,
        3.9,
        130.6,
        57.5,
        pw.Center(
          child:
              logo ??
              pw.Text(
                l.name,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontSize: 5.55, fontWeight: pw.FontWeight.bold),
              ),
        ),
      ),
      down(134.5, 2.5, 63.2),
      at(
        139.8,
        5.3,
        158,
        57,
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              [?l.address, if (l.mobile != null) 'Mobile : ${l.mobile}', ?l.website].join('   '),
              maxLines: 5,
              overflow: pw.TextOverflow.clip,
              style: style(7.6, false).copyWith(lineSpacing: 0.85),
            ),
            pw.SizedBox(height: 0.6),
            if (l.gstNumber != null) pw.Text('GST NO : ${l.gstNumber}', style: style(7.6, false)),
          ],
        ),
      ),
      down(301.8, 2.5, 63.2, thick),
      across(303.3, right, mid),
      for (final x in [356.5, 432.2, 486.2]) down(x, 2.5, 63.2),
      meta(303.3, 2.5, 356, mid, 'CONSIGNMENT'),
      value(357.3, 2.5, 432, mid, number),
      meta(433, 2.5, 486, mid, 'DATE'),
      value(487, 2.5, 560, mid, d.bookingDate == null ? '' : _isoDate.format(d.bookingDate!)),
      meta(303.3, mid + thin, 356, 63.2, 'FROM'),
      value(357.3, mid + thin, 429, 63.2, from),
      meta(433, mid + thin, 486, 63.2, 'DESTINATION'),
      value(487, mid + thin, 557, 63.2, to),
      across(0.75, right, 63.2, thick),

      // Consignor | consignee | barcode.
      // The sender's phone is left out on purpose (owner's choice).
      ...party(1, 174.2, 'CONSIGNOR', d.senderName, d.senderAddress, null),
      ...party(175, 386.5, 'CONSIGNEE', d.receiverName, d.receiverAddress, d.receiverContact),
      ...party(387.2, right - thin, 'BARCODE', null, null, null),
      down(174.2, 64.8, 106),
      down(386.5, 64.8, 106),
      at(474.1 - barsWidth / 2, 77, barsWidth, 21.8, pw.BarcodeWidget(barcode: code, data: number, drawText: false)),
      cell(387.2, 98.6, 560.5, 105.8, number, px: 8.65, bold: false),
      across(0.75, right, 106, thick),

      // Pieces, weights and invoice.
      for (final (x, x2, h1, v1, h2, v2) in [
        (1.0, 68.5, 'No. of Piece', '${d.packages}', 'Invoice Value', n2(d.invoiceValue)),
        (69.2, 136.0, 'Actual Weight', n2(d.actualWeight), 'Invoice No', '0'),
        (136.8, 204.2, 'Chargeable Weight', n2(d.chargeableWeight), 'Vehicle No', ''),
      ]) ...[
        ...head(x, 107.5, x2, 119.5, h1),
        cell(x, 119.5, x2, 135.2, v1, px: 12),
        across(x, x2, 135.2),
        ...head(x, 136, x2, 148, h2),
        cell(x, 148, x2, 158.5, v2, px: 8, bold: false),
        across(x, x2, 158.5),
        down(x2, 107.5, 159.2),
      ],

      // Risk, terms and signatures.
      at(
        4.1,
        160.4,
        199,
        8,
        pw.RichText(
          maxLines: 1,
          text: pw.TextSpan(
            children: [
              pw.TextSpan(text: "AT OWNER'S RISK / CARRIER'S RISK", style: style(7.4, true)),
              pw.TextSpan(text: ' If Insured details of Insurance Policy', style: style(7.4, false)),
            ],
          ),
        ),
      ),
      text(4.1, 167.1, 'Policy No :'),
      text(52.0, 167.1, 'Date:'),
      text(84.0, 167.1, 'Insurance Company :'),
      text(4.1, 173.8, 'Insurance Value : ${n2(d.declaredValue)}'),
      for (final (x, s) in [
        (4.1, 'Invoice'),
        (28.9, 'Y'),
        (40.2, 'N'),
        (49.3, 'Packing List'),
        (86.4, 'Y'),
        (98.2, 'N'),
        (106.6, 'Permit / Form'),
        (147.3, 'Y'),
        (159.4, 'N'),
      ])
        text(x, 180.8, s),
      for (final x in [23.9, 33.9, 81.0, 92.0, 142.2, 153.2]) tick(x),
      across(1, 204.2, 189.2),
      for (final (i, s) in const [
        'I/We hereby agree to the terms & conditions setout on the reverse of this',
        "customer's copy & declare that contents on this way bill are true and correct.",
        'The To-pay Freight has may/our consent and will be paid by the Consignee',
        'along with Service Charges as applicable at the time of Delivery.',
      ].indexed)
        text(4.1, 191.1 + i * 6.5, s),
      ...blank(4.1, 220.2, 'Name :', 23.5, 145.8),
      ...blank(4.1, 229.2, 'Signature :', 32.5, 79.8),
      text(4.1, 238.2, 'Received By ${l.name}.', w: 199),
      ...blank(4.1, 247.2, 'Name:', 22, 124.8),
      text(4.1, 256.2, 'Date'),
      text(62.5, 256.2, 'Time'),
      cell(
        80,
        256.2,
        192.9,
        263,
        'Booking Incharge${d.bookedBy == null ? '' : ' : ${d.bookedBy}'}',
        px: 7.4,
        bold: false,
        to: pw.Alignment.topRight,
      ),
      down(204.2, 107.5, bottom),

      // Volumetric weight and payment.
      ...head(205, 107.5, 291.2, 124, 'VOLUMETRIC CHARGE\nWEIGHT', lines: 2),
      for (final (x, x2, h, v) in [
        (205.0, 233.5, 'Length', d.length),
        (234.2, 262.0, 'Breadth', d.width),
        (262.8, 291.2, 'Height', d.height),
      ]) ...[
        cell(x, 123.4, x2, 129.4, h, px: 7),
        cell(x, 129.6, x2, 135.8, size(v), px: 7, bold: false),
        if (x2 < 291) down(x2, 124, 143.5),
      ],
      across(205, 291.2, 129.2),
      across(205, 291.2, 143.5),
      cell(205, 144.6, 247.8, 157.8, 'ACTUAL\nWEIGHT', px: 7, lines: 2),
      cell(248.5, 145.9, 291.2, 152.2, 'VOLUMETRIC', px: 7),
      across(205, 291.2, 158.5),
      cell(205, 159.2, 247.8, 178, n2(d.actualWeight), px: 12),
      cell(248.5, 159.2, 291.2, 178, n2(d.volumetricWeight), px: 12),
      across(205, 291.2, 178),
      cell(205, 178.8, 247.8, 187.8, 'D.O.D', px: 7),
      cell(248.5, 178.8, 291.2, 187.8, 'C.O.D', px: 7),
      across(205, 291.2, 187.8),
      across(205, 291.2, 205),
      down(247.8, 144.2, 205),
      text(207.8, 214.6, 'MODE OF PAYMENT', px: 8, bold: true),
      across(205, 291.2, 223.8),
      cell(205, 224.5, 291.2, 242.5, d.payment.text, px: 13),
      across(205, 291.2, 242.5),
      text(207.8, 246.1, 'TO PAY', px: 8, bold: true),
      if (d.payment.toPay)
        text(207.8, 252.8, 'Amount : ${n2(d.netTotal)}', px: 8, w: 83)
      else
        ...blank(207.8, 252.8, 'Amount :', 233.6, 287, px: 8),
      down(291.2, 107.5, bottom),

      // Charges.
      ...head(292, 107.5, 344.5, 124, 'CHARGES'),
      ...head(345.2, 107.5, 387.2, 124, 'AMOUNT Rs.'),
      for (final (i, (name, value)) in charges.indexed) ...[
        cell(292, chargeRows[i].$1, 344.5, chargeRows[i].$2, name, px: i == 2 ? 10.5 : 9),
        cell(
          i == 2 && credit ? 346 : 345.2,
          chargeRows[i].$1,
          i == 2 && credit ? 386.5 : 383,
          chargeRows[i].$2,
          hidden ? '' : value,
          px: i == 2 ? 10.5 : 9,
          lines: 2,
          to: pw.Alignment.centerRight,
        ),
        across(292, 387.2, chargeRows[i].$2),
      ],
      down(344.5, 107.5, bottom),
      down(387.2, 107.5, bottom),

      // Instructions, receipt and office use.
      ...head(388, 107.5, right - thin, 124, 'SPECIAL INSTRUCTIONS'),
      at(
        392.2,
        128.2,
        164,
        38,
        pw.Text(d.remarks ?? '', maxLines: 5, overflow: pw.TextOverflow.clip, style: style(8, false)),
      ),
      for (final (y, s) in const [
        (170.6, 'Received above shipment in order and good condition.'),
        (184.1, 'Date :'),
        (190.8, 'Time :'),
        (197.6, "Receiver's Name, Sign & Stamp"),
        (234.3, 'FOR OFFICE USE ONLY'),
      ])
        text(392.2, y, s, px: 7.6, bold: true),
      across(388, right, 230.5),
      ...blank(392.2, 247.8, 'Received By :', 431.5, 493.8, bold: true, px: 7.6),
      ...blank(392.2, 254.6, 'Date :', 409.8, 472, bold: true, px: 7.6),
      cell(490, 255.7, 556.8, 261.7, label, px: 7, to: pw.Alignment.centerRight),
    ],
  );
}
