# Quick Booking (mobile) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the app's 4-step Book screen with a one-scroll Quick Booking screen that has every function of the web Quick Booking.

**Architecture:** Pure rules (GST / invoices / E-Way Bill) ported from the web into one Dart file; `BookingDraft` reshaped to hold the batch + parcel fields and the locks, and to build the create request; `BookingRepository` gains customer fills and per-service pricing through the existing server preview; `booking_page.dart` is rewritten as one scrolling form with a sticky bottom bar. Riverpod and go_router as today.

**Tech Stack:** Flutter / Dart, flutter_riverpod, go_router, dio (via `ApiClient`), flutter_test with the fake server already used in `test/booking_test.dart`.

**Spec:** `docs/superpowers/specs/2026-12-20-quick-booking-design.md` (read it first; this plan argues from it). Web source the spec mirrors: `~/software/courier-management-backend/frontend/src/app/features/shipment/quick-booking.ts`, `quick-booking-gst.util.ts`, `invoice-lines.util.ts`, `gst.util.ts`, `consignee-from-customer.util.ts`.

## Global Constraints

- No server change. Endpoints: `GET /api/v1/customers`, `GET /api/v1/customers/{id}`, `POST /api/v1/shipments/preview`, `POST /api/v1/shipments`, `GET /api/v1/global-masters/pincodes`, `GET /api/v1/global-masters/pincodes/{id}`, `GET /api/v1/global-masters/pincodes/{id}/areas`, `GET /api/v1/master/service-types` (ACTIVE only), `GET /api/v1/master/payment-modes`, `GET /api/v1/company-settings`.
- Weight is typed in **grams**, sent as kg (grams / 1000).
- Credit Client is **optional**; with none, a PAID / TO_PAY choice shows and is required.
- Client default payment mode → mode code: `CREDIT` → `TBB`, `TOPAY` → `TO_PAY` (or `TOPAY`), `PAID` → `PAID`, anything else → `TBB`. Match on `Option.code`.
- E-Way Bill needed when declared value is **strictly greater** than Company Settings `ewayBill.ewayBillMandatoryValue`.
- Shipment No max 30 chars; invoice number text max 500 chars; phone 10 digits after stripping a leading `+91`, `91` or `0`.
- Request: `shipmentType` `DOCUMENT` / `NON_DOCUMENT`, `deliveryType: 'DOOR'`, `invoiceValue = declaredValue`, one item (`Document` / `Parcel`, quantity = pieces, weight kg, declared value, `hsnCode` + `quantityUnit: 'NOS'` when HSN typed).
- Copy (exact): "Quick booking", "BATCH · KEPT FOR EVERY PARCEL", "THIS PARCEL", "Unlock all" / "Lock all", "Required: <A>, <B>.", "<number> booked", "Reprint", "Book", "Book and print", "Insufficient wallet balance — recharge the wallet or use another payment mode.", "Could not book this shipment.", "No areas found for this pincode.", "No pincode on file for <name> — check the Sender Pincode.", "Enter the receiver pincode, pieces and weight to see the price", "Calculating price…", "Price is set on booking".
- Work on a branch (e.g. `feat/quick-booking`), not `main`: `main` has unrelated uncommitted edits (`ui.dart`, `pdf_documents.dart`, `drs_repository.dart`, `receive_page.dart`, `bookings_list_page.dart`). Do not stage them.

## Review Focus

1. **Stale price.** User edits weight, then taps Book before the new price arrives: the app must not book at the old price — Book waits for (or refuses until) the price for the current inputs. Test in Task 4.
2. **Double tap / timeout on Book.** Two taps make one `POST /shipments`; a timeout warns about a possible duplicate, keeps the form, and does not retry (keep the existing behaviour). Test in Task 4.
3. **Client with no pincode on file.** Sender pincode keeps its value and the "No pincode on file…" message shows. Test in Task 3.
4. **Receiver pincode not in the master.** "No areas found for this pincode." shows; price still requested without an area. Test in Task 4.
5. **Phone pasted as `+91 98765 43210`.** Stored as `9876543210`. Test in Task 2.

---

### Task 1: GST, invoice and E-Way Bill rules

**Files:**
- Create: `lib/features/booking/application/gst_rules.dart`
- Test: `test/booking_rules_test.dart`

**Interfaces:**
- Produces:
  - `class InvoiceLine { const InvoiceLine({this.no = '', this.value = ''}); final String no; final String value; InvoiceLine copyWith({String? no, String? value}); }`
  - `class EwayInput { const EwayInput({this.ewayBillNumber = '', required this.invoiceDate, this.consignorGstin = '', this.consigneeGstin = '', this.hsnCode = ''}); … DateTime invoiceDate; copyWith(...) }`
  - `bool ewayBillRequired(num? declared, num? threshold)`
  - `String? gstinError(String raw)`
  - `num invoiceTotal(List<InvoiceLine> lines)`
  - `String? invoiceNumberText(List<InvoiceLine> lines)` — one → its number; several → `"INV-1 (₹5,000), INV-2"` (en-IN grouping)
  - `String? quickGstReason({required bool required, required List<InvoiceLine> invoices, required num? declared, required EwayInput eway})`
  - `Map<String, dynamic>? gstBlock(List<InvoiceLine> invoices, EwayInput eway)`
  - `Map<String, dynamic>? ewayBillBlock(bool required, List<InvoiceLine> invoices, EwayInput eway)`
  - `const invoiceTextMax = 500;`

- [ ] **Step 1: Write the failing tests** (port `quick-booking-gst.util.spec.ts`, `invoice-lines.util.spec.ts` and the GSTIN cases of `gst.util.spec.ts` from the web; add at least):

```dart
test('E-Way Bill needed only strictly above the threshold', () {
  expect(ewayBillRequired(50000, 50000), isFalse);
  expect(ewayBillRequired(50001, 50000), isTrue);
  expect(ewayBillRequired(null, 50000), isFalse);
  expect(ewayBillRequired(60000, null), isFalse);
});
test('GSTIN: blank and URP pass; wrong check character is named', () {
  expect(gstinError(''), isNull);
  expect(gstinError('urp'), isNull);
  expect(gstinError('27AAPFU0939F1ZV'), isNull);
  expect(gstinError('27AAPFU0939F1ZW'), '27AAPFU0939F1ZW has a wrong check character; check for a typo.');
  expect(gstinError('ABC'), 'ABC is not a 15-character GSTIN.');
});
test('invoice text keeps each value when there are several', () {
  expect(invoiceNumberText([const InvoiceLine(no: ' INV-1 ', value: '5000')]), 'INV-1');
  expect(invoiceNumberText([const InvoiceLine(no: 'INV-1', value: '5000'), const InvoiceLine(no: 'INV-2')]), 'INV-1 (₹5,000), INV-2');
  expect(invoiceNumberText([const InvoiceLine()]), isNull);
});
test('reasons, in the web order', () {
  final e = EwayInput(invoiceDate: DateTime(2026, 12, 20));
  expect(quickGstReason(required: false, invoices: [const InvoiceLine(no: 'A', value: '100'), const InvoiceLine(no: 'B', value: '50')], declared: 200, eway: e),
      'The invoices add up to ₹150 but the Declared Value is ₹200.');
  expect(quickGstReason(required: true, invoices: [const InvoiceLine()], declared: 60000, eway: e), 'E-Way Bill needed: enter the invoice number.');
  expect(quickGstReason(required: true, invoices: [const InvoiceLine(no: 'A')], declared: 60000, eway: e), 'E-Way Bill needed: enter the HSN code (4, 6 or 8 digits).');
  expect(quickGstReason(required: true, invoices: [const InvoiceLine(no: 'A')], declared: 60000, eway: e.copyWith(ewayBillNumber: '123')), 'An E-Way Bill number is 12 digits.');
  expect(quickGstReason(required: true, invoices: [const InvoiceLine(no: 'A')], declared: 60000, eway: e.copyWith(hsnCode: '8471')), isNull);
});
test('blocks: null when nothing typed; E-Way block only when required, first invoice, upper-case GSTIN', () {
  final e = EwayInput(invoiceDate: DateTime(2026, 12, 20), consignorGstin: '27aapfu0939f1zv');
  expect(gstBlock([const InvoiceLine()], EwayInput(invoiceDate: DateTime(2026, 12, 20))), isNull);
  expect(ewayBillBlock(false, [const InvoiceLine(no: 'A')], e), isNull);
  expect(ewayBillBlock(true, [const InvoiceLine(), const InvoiceLine(no: 'B')], e), {
    'ewayBillNumber': null, 'invoiceNumber': 'B', 'invoiceDate': '2026-12-20', 'documentType': 'INVOICE',
    'consignorGstin': '27AAPFU0939F1ZV', 'consigneeGstin': null,
  });
});
```

- [ ] **Step 2: Run** `flutter test test/booking_rules_test.dart` — expect FAIL (file missing).
- [ ] **Step 3: Implement `gst_rules.dart`.** Straight port of the four web utils named above. GSTIN check character (mod-36 over the first 14, odd positions ×2) as in `gst.util.ts` `gstinCheckCharacter`; shape `^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$`. Dates go out with `Fmt.apiDate`. Money in messages formatted like the web (`₹150`, no decimals when whole).
- [ ] **Step 4: Run** `flutter test test/booking_rules_test.dart` — expect PASS.
- [ ] **Step 5: Commit** `feat(booking): port Quick Booking GST and invoice rules`.

---

### Task 2: Reshape `BookingDraft` for Quick Booking

**Files:**
- Modify: `lib/features/booking/application/booking_draft.dart` (rewrite)
- Modify: `lib/features/vendor/presentation/pickups_page.dart:138-152` (prefill with new field names)
- Test: `test/booking_rules_test.dart` (new group `draft`), `test/vendor_test.dart` (update the pickup-prefill expectations only)

**Interfaces:**
- Consumes: Task 1 (`InvoiceLine`, `EwayInput`, `gstBlock`, `ewayBillBlock`, `invoiceNumberText`).
- Produces:
  - `enum BookingLock { client, consignor, senderPincode, parcelType, pieces, weight, consignee, receiverPincode, address, phone, declared, invoice }` and `const batchLocks = {client, consignor, senderPincode, parcelType};`
  - `class BookingDraft` (immutable, `copyWith`, `const BookingDraft()` = empty with `locks: batchLocks`, `pieces: '1'`, `parcelType: ParcelType.parcel`). Fields:
    batch — `String? clientId, String clientName, String? paymentModeId, String consignorName, String consignorMobile, String consignorAddress, String senderPincode, ParcelType parcelType`;
    parcel — `String shipmentNo, String pieces, String weightGrams, String consigneeName, String receiverPincode, String? areaId, String address, String phone, String declared, List<InvoiceLine> invoices, EwayInput eway, String? serviceTypeId`;
    other — `Set<BookingLock> locks, String? pickupId, String? pickupNo`.
  - `enum ParcelType { document, parcel }`
  - `num get weightKg` (grams / 1000), `int get piecesCount`, `num? get declaredValue`
  - `BookingDraft toggleLock(BookingLock k)`, `BookingDraft toggleAllBatch()`, `bool get allBatchLocked`
  - `BookingDraft afterBooking()` — clears every unlocked field (rules: spec "Book" section; shipmentNo always; E-Way number + HSN always; consignor GSTIN kept only if `client` locked; consignee GSTIN kept only if `consignee` locked; invoice date kept only if `invoice` locked; `pickupId`/`pickupNo` always cleared; unlocked client also clears `paymentModeId`, `consignorMobile`, `consignorAddress`).
  - `Map<String, dynamic> toCreateRequest(String branchId, {required num? ewayThreshold})` — body as web `book()` (Global Constraints) plus `pickupId` when set; `senderAddress` = consignor address or consignor name; `senderContact` = consignor mobile or phone.
  - `static String cleanPhone(String raw)` — digits, strip leading `91`/`0` when that leaves 10, max 10.
  - `bookingDraftProvider` / `BookingDraftController` keep their names (`update`, `reset`).
- Delete from the draft: items list, dimensions, extra charges, appointment, insurance, remarks, delivery type, area label, photo fields, `estimateChargeableWeight` (check `grep -rn` for other users first; `_estimate` in the repository moves to Task 3's simplified fallback).

- [ ] **Step 1: Write the failing tests** (group `draft`):

```dart
test('new draft: batch locked, one piece, parcel', () {
  const d = BookingDraft();
  expect(d.locks, batchLocks);
  expect(d.pieces, '1');
  expect(d.parcelType, ParcelType.parcel);
});
test('afterBooking keeps locked, clears the rest, always clears shipment no and E-Way no', () {
  final d = const BookingDraft().copyWith(
    clientId: 'c1', consignorName: 'Krupa', senderPincode: '411001', shipmentNo: 'X1', pieces: '3', weightGrams: '1500',
    consigneeName: 'Ram', receiverPincode: '442401', phone: '9876543210', declared: '100', pickupId: 'p1',
    eway: EwayInput(invoiceDate: DateTime(2026, 12, 20), ewayBillNumber: '123412341234', hsnCode: '8471'),
  ).toggleLock(BookingLock.consignee);
  final n = d.afterBooking();
  expect([n.clientId, n.consignorName, n.senderPincode, n.consigneeName], ['c1', 'Krupa', '411001', 'Ram']);
  expect([n.shipmentNo, n.weightGrams, n.receiverPincode, n.phone, n.declared], ['', '', '', '', '']);
  expect(n.pieces, '1');
  expect([n.eway.ewayBillNumber, n.eway.hsnCode, n.pickupId], ['', '', null]);
});
test('phone: +91, 91 and 0 prefixes are dropped', () {
  expect(BookingDraft.cleanPhone('+91 98765 43210'), '9876543210');
  expect(BookingDraft.cleanPhone('09876543210'), '9876543210');
  expect(BookingDraft.cleanPhone('98765432109999'), '9876543210');
});
test('create request: grams to kg, document type, invoice text, E-Way only above threshold', () {
  final d = const BookingDraft().copyWith(
    clientId: 'c1', paymentModeId: 'pm-tbb', consignorName: 'Krupa', senderPincode: '411001', parcelType: ParcelType.document,
    pieces: '2', weightGrams: '1500', consigneeName: 'Ram', receiverPincode: '442401', areaId: 'a1',
    address: 'Main Rd', phone: '9876543210', declared: '60000', serviceTypeId: 'svc-1',
    invoices: [const InvoiceLine(no: 'INV-1', value: '60000')],
    eway: EwayInput(invoiceDate: DateTime(2026, 12, 20), hsnCode: '8471'),
  );
  final r = d.toCreateRequest('br-1', ewayThreshold: 50000);
  expect(r['shipmentType'], 'DOCUMENT');
  expect(r['deliveryType'], 'DOOR');
  expect(r['items'], [{'itemName': 'Document', 'quantity': 2, 'weight': 1.5, 'declaredValue': 60000, 'hsnCode': '8471', 'quantityUnit': 'NOS'}]);
  expect([r['declaredValue'], r['invoiceValue'], r['invoiceNumber'], r['businessCustomerId']], [60000, 60000, 'INV-1', 'c1']);
  expect(r['ewayBill'], isNotNull);
  expect(d.copyWith(declared: '50000').toCreateRequest('br-1', ewayThreshold: 50000)['ewayBill'], isNull);
});
```

- [ ] **Step 2: Run** `flutter test test/booking_rules_test.dart` — expect FAIL.
- [ ] **Step 3: Rewrite `booking_draft.dart`** to the Interfaces above. Update `pickups_page.dart` prefill: `consignorName`, `consignorMobile` (via `cleanPhone`), `consignorAddress`, `senderPincode`, `pieces` (actual else expected parcels), `weightGrams` (`actualWeightKg * 1000`, whole number), `pickupId`, `pickupNo`.
- [ ] **Step 4: Run** `flutter test test/booking_rules_test.dart test/vendor_test.dart` — expect PASS. (`booking_test.dart` and the old page will not compile until Task 4; run only these files here.)
- [ ] **Step 5: Commit** `feat(booking): reshape booking draft for Quick Booking`.

---

### Task 3: Data — customer fills, pincode by id, service days, per-service prices

**Files:**
- Modify: `lib/features/booking/data/booking_repository.dart`
- Modify: `lib/features/masters/data/masters.dart`
- Test: `test/booking_rules_test.dart` (group `data`, using `FakeAdapter`-style server from `test/booking_test.dart` setup helpers)

**Interfaces:**
- Consumes: Task 2 `BookingDraft` (`toCreateRequest`).
- Produces:
  - `class PartyFill { final String name; final String phone; final String address; final String? pincode; final String? pincodeId; final String? gstin; }`
  - `CustomerDetail` gains `String? gstin` (`gstNumber`), `String? defaultPaymentMode` (exists), and `PartyFill consignorFill()` / `PartyFill consigneeFill()` — port of `consignee-from-customer.util.ts` (default pickup / delivery address, else any active `PICKUP`/`DELIVERY`/`BOTH`, else billing with `billingPincode`).
  - `Option` gains `int? deliveryDays` (from `deliveryDays`); `String get daysLabel` → `0` = "Same day", `1` = "1 day", `n` = "n days", null = "".
  - `MastersRepository.pincodeCode(String pincodeId) → Future<String?>` (`GET /api/v1/global-masters/pincodes/{id}`, field `code`, null unless 6 digits).
  - `BookingRepository.resolvePincode(PartyFill f) → Future<String?>` — `pincode` if 6 digits, else `pincodeCode(pincodeId)`, else null; errors → null.
  - `String? paymentModeIdFor(String? clientDefault, List<Option> modes)` (top-level, pure) — mapping in Global Constraints; no client → null.
  - `class ServicePrice { final Option service; final num? net; final String? error; final bool exact; }`
  - `BookingRepository.priceServices(BookingDraft d, {required String branchId, required List<Option> services}) → Future<List<ServicePrice>>` — one `preview` per service with `serviceTypeId` set, in parallel; each failure becomes `error` = server message (or "Could not price this service."); `exact: false` when the server has no preview endpoint (keep the existing 404/405 fallback, reduced to "no net").
  - `previewBody` updated to the new draft (placeholders for names / contacts as today).

- [ ] **Step 1: Write the failing tests:**

```dart
test('client default payment mode maps to the mode code', () {
  final modes = [Option(id: 'p', code: 'PAID', name: 'Paid'), Option(id: 't', code: 'TBB', name: 'TBB'), Option(id: 'tp', code: 'TO_PAY', name: 'To pay')];
  expect(paymentModeIdFor('CREDIT', modes), 't');
  expect(paymentModeIdFor('TOPAY', modes), 'tp');
  expect(paymentModeIdFor('PAID', modes), 'p');
  expect(paymentModeIdFor('WHATEVER', modes), 't');
  expect(paymentModeIdFor(null, modes), isNull);
});
test('consignor fill: default pickup address, else billing with its pincode', () { /* two CustomerDetail.fromJson fixtures; assert address text, pincodeId / pincode, gstin */ });
test('client with no pincode anywhere resolves to null (caller shows the warning)', () async { /* fill with neither pincode nor pincodeId → resolvePincode == null, no request made */ });
test('service days label', () {
  expect(const Option(id: 'a', code: 'S', name: 'S', deliveryDays: 0).daysLabel, 'Same day');
  expect(const Option(id: 'a', code: 'S', name: 'S', deliveryDays: 3).daysLabel, '3 days');
});
test('priceServices: one preview per service; a failure stays on its service', () async {
  /* fake server: preview with serviceTypeId svc-1 → netAmount 412; svc-2 → 422 {message: 'No rate for this lane'} */
  /* expect [ServicePrice(net: 412), ServicePrice(net: null, error: 'No rate for this lane')] and 2 preview calls carrying their serviceTypeId */
});
```

- [ ] **Step 2: Run** `flutter test test/booking_rules_test.dart` — expect FAIL.
- [ ] **Step 3: Implement** the Interfaces in the two files.
- [ ] **Step 4: Run** `flutter test test/booking_rules_test.dart` — expect PASS.
- [ ] **Step 5: Commit** `feat(booking): customer fills and per-service prices for Quick Booking`.

---

### Task 4: Quick Booking screen

**Files:**
- Modify: `lib/features/booking/presentation/booking_page.dart` (rewrite; keep class `BookingPage`)
- Create: `lib/features/booking/presentation/quick_fields.dart` (field box with label + optional lock, segmented choice, suggestion field)
- Test: `test/booking_test.dart` (replace the `booking screen` group; keep its fake `server` and add cases)

**Interfaces:**
- Consumes: Tasks 1–3; `ScannerPage.scan(context, title: 'Scan shipment number')` (`lib/core/widgets/scanner_page.dart:51`); `openShipmentCopy(context, ref, id, number)` (`lib/features/documents/document_page.dart:63`); `serviceTypesProvider`, `paymentModesProvider`, `bookingSettingsProvider`, `branchNamesProvider`, `sessionProvider` (`operatingBranchId`), `Permissions.shipmentCreate`.
- Produces: `quick_fields.dart` — `QuickField({required String label, bool required = false, BookingLock? lock, required bool locked, VoidCallback? onLock, required Widget child})`, `QuickSegment<T>({required List<(T, String)> options, required T value, required ValueChanged<T> onChanged})`, `SuggestField<T>({required TextEditingController controller, required Future<List<T>> Function(String) search, required String Function(T) label, required ValueChanged<T> onPick, String? useTypedLabel})`.

Layout, copy, field order and behaviour: spec "Screen" section and the approved mockup (one scroll, batch area pink, two-per-row where the spec says, sticky bottom bar, snackbar with Reprint, "N booked" chip). Keyboard: every text field `textInputAction: next` moving to the next field in spec order; the last field `done` → Book and print. Prices: debounce 500 ms, latest round only (keep a round counter), one service auto-selected when exactly one active; cards when 2+. Book: validates missing fields in spec order → snackbar "Required: …" + focus first missing; then `quickGstReason`; then waits if a price round for the current inputs is still running; refuses with "Could not price this service." if the chosen service has an error; posts once (`_submitting` guard); on success snackbar + `afterBooking()` + `Book and print` opens `openShipmentCopy`; errors as spec "Book"; timeout keeps the current duplicate warning text and does not retry.

- [ ] **Step 1: Write the failing widget tests** (names; each asserts what its name says):
  - `fills a parcel, shows the Standard price and books once with the request body` (asserts one POST, body has `bookingBranchId`, `serviceTypeId: 'svc-1'`, weight 1.5 for "1500", `businessCustomerId` null and `paymentModeId` of the PAID choice)
  - `no client: PAID / TO_PAY shows and is required; picking a client hides it and uses the client's mode`
  - `picking a client fills consignor, address, sender pincode and consignor GSTIN`
  - `client without a pincode keeps the sender pincode and warns` → text "No pincode on file for Krupa — check the Sender Pincode."
  - `after booking: locked fields stay, unlocked clear, shipment no clears, "<number> booked" with Reprint`
  - `Unlock all unlocks the batch; booking then clears the client too`
  - `missing fields: one message listing them, nothing posted` → "Required: Consignee Name, Receiver Pincode, Address, Phone, Declared Value."
  - `E-Way Bill box appears only above the threshold and blocks booking without HSN`
  - `receiver pincode not in the master shows "No areas found for this pincode." and still prices`
  - `editing weight then tapping Book at once books at the new price, never the old` (preview for old weight answers late)
  - `double tap on Book posts once`
  - `timeout on booking warns about duplicates, keeps the form, does not retry` (port the existing test)
  - `typed shipment number is sent; blank is left to the server` (port)
  - `booking a vendor pickup sends pickupId and the pickup prefill shows` (port)
  - `consignee suggestion fills name, address, phone and receiver pincode`
- [ ] **Step 2: Run** `flutter test test/booking_test.dart` — expect FAIL.
- [ ] **Step 3: Implement** `quick_fields.dart`, then the page.
- [ ] **Step 4: Run** `flutter test test/booking_test.dart test/booking_rules_test.dart` — expect PASS.
- [ ] **Step 5: Commit** `feat(booking): Quick Booking screen replaces the 4-step Book`.

---

### Task 5: Remove the old flow, full check, run on the emulator

**Files:**
- Delete: `lib/features/booking/presentation/booking_done_page.dart`, `lib/features/booking/presentation/photo_details.dart` (and `party_text.dart` / its test only if `grep -rn` shows no other user)
- Modify: `lib/router.dart:108-115` (drop `/bookings/done/:id`; `/bookings/new` stays → `BookingPage`)
- Modify: any test or code still importing the deleted files (`grep -rn "booking_done_page\|photo_details" lib test`)

- [ ] **Step 1:** Delete / unwire as above.
- [ ] **Step 2: Run** `flutter analyze` — expect "No issues found!".
- [ ] **Step 3: Run** `flutter test` — expect all tests pass.
- [ ] **Step 4: Run on the emulator against prod** (`flutter run -d emulator-5554 --dart-define=API_BASE_URL=https://vendor.amazinglpl.com --dart-define=APP_ENV=prod`): open Book, pick a client, type a receiver pincode, pieces and weight; check the place name, the "Standard · 3 days" price, locks, keyboard Next order and the E-Way box above ₹50,000. **Do not tap Book on prod** (it creates a real shipment); booking is covered by the widget tests, or by a local backend if the user wants a live booking.
- [ ] **Step 5: Commit** `chore(booking): remove the old Book wizard and Booked page`.
