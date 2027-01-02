import 'package:intl/intl.dart';

import '../../../core/format.dart';

/// Quick Booking's GST, invoice and E-Way Bill rules, ported from the web
/// (`quick-booking-gst.util.ts`, `invoice-lines.util.ts`, `gst.util.ts`).
/// UX only: the server checks everything again.

/// Server limit for the shipment's invoice number text.
const invoiceTextMax = 500;

/// Server limits for one invoice number, and for the invoices of one booking.
const invoiceNoMax = 50;
const invoicesMax = 20;

/// One consignor invoice, every part kept as typed.
class InvoiceLine {
  const InvoiceLine({this.no = '', this.value = '', this.eway = ''});

  final String no;
  final String value;

  /// This invoice's E-Way Bill No (12 or 14 digits); required above the company threshold.
  final String eway;

  InvoiceLine copyWith({String? no, String? value, String? eway}) =>
      InvoiceLine(no: no ?? this.no, value: value ?? this.value, eway: eway ?? this.eway);

  @override
  bool operator ==(Object other) =>
      other is InvoiceLine && other.no == no && other.value == value && other.eway == eway;

  @override
  int get hashCode => Object.hash(no, value, eway);
}

/// What the E-Way Bill box holds.
class EwayInput {
  const EwayInput({
    this.ewayBillNumber = '',
    required this.invoiceDate,
    this.consignorGstin = '',
    this.consigneeGstin = '',
    this.hsnCode = '',
  });

  final String ewayBillNumber;
  final DateTime invoiceDate;
  final String consignorGstin;
  final String consigneeGstin;
  final String hsnCode;

  EwayInput copyWith({
    String? ewayBillNumber,
    DateTime? invoiceDate,
    String? consignorGstin,
    String? consigneeGstin,
    String? hsnCode,
  }) => EwayInput(
    ewayBillNumber: ewayBillNumber ?? this.ewayBillNumber,
    invoiceDate: invoiceDate ?? this.invoiceDate,
    consignorGstin: consignorGstin ?? this.consignorGstin,
    consigneeGstin: consigneeGstin ?? this.consigneeGstin,
    hsnCode: hsnCode ?? this.hsnCode,
  );
}

final _rupees = NumberFormat.decimalPattern('en_IN')..maximumFractionDigits = 2;
String _inr(num v) => '₹${_rupees.format(v)}';

num? _positive(String v) {
  final n = num.tryParse(v.trim());
  return n != null && n > 0 ? n : null;
}

/// Above the company's threshold: strictly greater, as the server's `EwayBillServiceImpl.isRequired`.
bool ewayBillRequired(num? declared, num? threshold) => declared != null && threshold != null && declared > threshold;

final _gstinShape = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$');
const _codePoints = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

String _gstinCheckCharacter(String first14) {
  var sum = 0;
  for (var i = 0; i < 14; i++) {
    final product = _codePoints.indexOf(first14[i]) * (i.isEven ? 1 : 2);
    sum += product ~/ 36 + product % 36;
  }
  return _codePoints[(36 - sum % 36) % 36];
}

/// Why a typed GSTIN is wrong, or null. Blank and `URP` (unregistered) pass.
String? gstinError(String raw) {
  final v = raw.trim().toUpperCase();
  if (v.isEmpty || v == 'URP') return null;
  if (!_gstinShape.hasMatch(v)) return '$v is not a 15-character GSTIN.';
  if (_gstinCheckCharacter(v.substring(0, 14)) != v[14]) return '$v has a wrong check character; check for a typo.';
  return null;
}

/// An E-Way Bill No: 12 digits, or 14 (issued from 1 Jan 2027).
final ewayBillNoShape = RegExp(r'^(\d{12}|\d{14})$');

/// Whether this invoice's value is above the threshold, so it needs its own E-Way Bill No.
bool invoiceNeedsEway(InvoiceLine l, num? threshold) => ewayBillRequired(_positive(l.value), threshold);

/// The first typed invoice that has an E-Way Bill No; it stands in for a blank shipment number.
InvoiceLine? _firstWithEway(List<InvoiceLine> invoices) =>
    invoices.where((l) => l.no.trim().isNotEmpty && l.eway.trim().isNotEmpty).firstOrNull;

/// Sum of the typed invoice values (blank or invalid count as 0).
num invoiceTotal(List<InvoiceLine> lines) => lines.fold<num>(0, (s, l) => s + (_positive(l.value) ?? 0));

/// What the shipment stores as its invoice number: one invoice is its number; several are
/// "INV-1 (₹5,000), INV-2" so each value is kept. Rows with no number are left out.
String? invoiceNumberText(List<InvoiceLine> lines) {
  final filled = lines.where((l) => l.no.trim().isNotEmpty).toList();
  if (filled.isEmpty) return null;
  if (filled.length == 1) return filled.first.no.trim();
  return filled
      .map((l) {
        final v = _positive(l.value);
        return v == null ? l.no.trim() : '${l.no.trim()} (${_inr(v)})';
      })
      .join(', ');
}

/// What is wrong with the invoice numbers themselves, or null. The box takes longer text on
/// purpose: cutting a pasted list at the limit would save a wrong number without a word.
String? _invoiceNumberError(List<InvoiceLine> lines) {
  for (final (i, l) in lines.indexed) {
    final length = l.no.trim().length;
    if (length > invoiceNoMax) {
      return 'Invoice no in row ${i + 1} is too long ($length characters, limit $invoiceNoMax). '
          'Put one invoice number in each row.';
    }
  }
  final filled = lines.where((l) => l.no.trim().isNotEmpty).length;
  if (filled == 0) return null;
  for (final (i, l) in lines.indexed) {
    final value = _positive(l.value);
    if (l.no.trim().isEmpty && value != null) {
      return 'Row ${i + 1} has a value of ${_inr(value)} but no invoice number.';
    }
  }
  if (filled > invoicesMax || invoiceNumberText(lines)!.length > invoiceTextMax) {
    return 'Too many invoices for one booking. Remove some and book them separately.';
  }
  return null;
}

/// Why Quick Booking cannot book yet for its invoices / GSTINs / E-Way Bill, or null.
String? quickGstReason({
  required bool required,
  required List<InvoiceLine> invoices,
  required num? declared,
  required EwayInput eway,
  required num? threshold,
}) {
  final numbers = _invoiceNumberError(invoices);
  if (numbers != null) return numbers;
  final filled = invoices.where((l) => l.no.trim().isNotEmpty).toList();
  final valued = filled.where((l) => _positive(l.value) != null).toList();
  if (filled.length > 1 && valued.length == filled.length && declared != null) {
    final sum = invoiceTotal(valued);
    if ((sum - declared).abs() > 0.005) {
      return 'The invoices add up to ${_inr(sum)} but the Declared Value is ${_inr(declared)}.';
    }
  }
  final gstin = gstinError(eway.consignorGstin) ?? gstinError(eway.consigneeGstin);
  if (gstin != null) return gstin;
  for (final l in filled) {
    final no = l.eway.trim();
    if (no.isNotEmpty && !ewayBillNoShape.hasMatch(no)) {
      return 'Invoice ${l.no.trim()}: an E-Way Bill No is 12 or 14 digits.';
    }
    if (no.isEmpty && invoiceNeedsEway(l, threshold)) {
      return 'Invoice ${l.no.trim()} is ${_inr(_positive(l.value)!)}: enter its E-Way Bill No.';
    }
  }
  if (!required) return null;
  final typed = eway.ewayBillNumber.trim();
  if (typed.isNotEmpty) return ewayBillNoShape.hasMatch(typed) ? null : 'An E-Way Bill number is 12 or 14 digits.';
  // An invoice's own bill already exists: nothing more to make one from.
  if (_firstWithEway(filled) != null) return null;
  if (filled.isEmpty) return 'E-Way Bill needed: enter the invoice number.';
  if (!RegExp(r'^(\d{4}|\d{6}|\d{8})$').hasMatch(eway.hsnCode.trim())) {
    return 'E-Way Bill needed: enter the HSN code (4, 6 or 8 digits).';
  }
  return null;
}

String? _gstinOrNull(String v) => v.trim().isEmpty ? null : v.trim().toUpperCase();

/// The request's `gst` block: every typed invoice and the party GSTINs; null when nothing was typed.
Map<String, dynamic>? gstBlock(List<InvoiceLine> invoices, EwayInput eway) {
  final list = [
    for (final l in invoices.where((l) => l.no.trim().isNotEmpty))
      {
        'invoiceNumber': l.no.trim(),
        'invoiceDate': Fmt.apiDate(eway.invoiceDate),
        'invoiceValue': _positive(l.value),
        if (l.eway.trim().isNotEmpty) 'ewayBillNumber': l.eway.trim(),
      },
  ];
  final consignor = _gstinOrNull(eway.consignorGstin);
  final consignee = _gstinOrNull(eway.consigneeGstin);
  if (list.isEmpty && consignor == null && consignee == null) return null;
  return {
    'invoices': list,
    'consignor': consignor == null ? null : {'gstin': consignor},
    'consignee': consignee == null ? null : {'gstin': consignee},
  };
}

/// The request's `ewayBill` block, only when one is required. Its invoice is the first typed one;
/// with the shipment number blank, the first invoice that has its own E-Way Bill No gives both
/// (as the web), so the server does not ask the GSP for a bill that already exists.
Map<String, dynamic>? ewayBillBlock(bool required, List<InvoiceLine> invoices, EwayInput eway) {
  if (!required) return null;
  final typed = eway.ewayBillNumber.trim();
  final fromInvoice = typed.isEmpty ? _firstWithEway(invoices) : null;
  final first = fromInvoice ?? invoices.where((l) => l.no.trim().isNotEmpty).firstOrNull;
  final number = fromInvoice?.eway.trim() ?? typed;
  return {
    'ewayBillNumber': number.isEmpty ? null : number,
    'invoiceNumber': first?.no.trim() ?? '',
    'invoiceDate': Fmt.apiDate(eway.invoiceDate),
    'documentType': 'INVOICE',
    'consignorGstin': _gstinOrNull(eway.consignorGstin),
    'consigneeGstin': _gstinOrNull(eway.consigneeGstin),
  };
}
