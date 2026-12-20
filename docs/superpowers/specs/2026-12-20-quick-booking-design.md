# Quick Booking on mobile — design

Date: 2026-12-20. Status: approved by the user (look: "simple one-scroll" mockup, 2026-12-20).

## Intent

Branch counter staff book many parcels in a row, often for one credit client. The web app
has a **Quick Booking** screen built for that (`courier-management-backend/frontend/src/app/features/shipment/quick-booking.ts`,
the version prod `vendor.amazinglpl.com` serves). The app's Book screen is a 4-step wizard
(Shipment → Charges → Parties → Summary) that is slow for a queue. The app's Book screen
becomes Quick Booking, matching the web screen.

## Goals

- One scrolling screen with the web screen's fields, order, rules and behaviour.
- Fast repeat booking: after Book the form stays open, unlocked fields clear, locked ones stay.
- Fewest taps: one scroll, no steps or Edit taps, keyboard Next walks the fields, service auto-picked.
- Every function of the web Quick Booking, adapted to a phone (see the table at the end).
- Same backend calls as today. No server change.

## Non-goals

- Bulk upload (web has a link to it; the app does not get one).
- "Book as branch / hub" picker for branch-less admins (the app always books for the session's operating branch).
- Keyboard shortcuts (Enter → next field is kept as the keyboard's Next action; no Ctrl+Enter).

## Anti-goals

- Walk-in / cash bookings must not become impossible (see Credit Client below).
- The vendor "Book from pickup" flow must not break.
- No booking with a price the user never saw: Book refuses (with a message) until a service has a price.

## Decisions made with the user

1. **Replace** the 4-step Book screen. `/bookings/new` (home "Book Shipment", Bookings "+ Book",
   drawer, vendor dashboard, pickups) opens Quick Booking.
2. **Credit Client is optional** (differs from web). With a client, payment mode comes from the
   client's default (CREDIT → TBB, TOPAY → TO_PAY, PAID → PAID, else TBB), as on the web. With no
   client, a **PAID / TO_PAY** choice shows in the Batch card and the consignor is typed by hand.
3. **Stay on the form** after booking. A snackbar says "Shipment X booked" with a **Print** action.
   **Book & Print** opens the print straight away. The Booked page is no longer used.
4. **Build by reshaping the existing page** (`lib/features/booking/presentation/booking_page.dart`
   and its draft), not a parallel new page.
5. **Drop the extras the web screen does not have**: fill from photo, L/W/H and volumetric weight,
   extra charges (other, ODA override, door delivery, appointment, insurance), delivery type,
   remarks, area picker, summary step.

## Approaches considered

- **Reshape existing page (chosen by user).** Keeps `BookingDraft`, `BookingRepository`, the
  customer search and the route; rewrites the page body. Trade-off: the draft carries fields the
  new screen no longer sets; they are removed or left at defaults.
- New page reusing the repository (recommended by Claude, not chosen): cleaner, same backend reuse,
  old page deleted afterwards.
- Embed the web page in a WebView: rejected (login, printing, phone layout).

## Screen (phone, one column)

Top to bottom:

Layout rules (approved mockup): one scroll, no steps, no collapsing, no Edit taps. Each field is a
bordered box with a small label inside (red * when required) and, where lockable, a lock icon
inside its right edge (grey open / red closed, one tap). Short fields share a row. The keyboard's
Next action moves to the next field; Done on the last field books (Book and print). After a booking
the focus goes to the first unlocked, empty field.

Header: back arrow, "Quick booking", and a green "N booked" chip (bookings made since the screen
opened).

**Batch area** (light pink background; header "BATCH · KEPT FOR EVERY PARCEL" with a lock icon and
an "Unlock all / Lock all" link):
- Credit Client (optional): type-ahead over business customers (`searchCustomers(businessOnly: true)`).
  Picking one loads the customer and fills Consignor Name, Consignor Address, consignor mobile,
  Sender Pincode (from the client's address pincode; if none, keep the current one and show
  "No pincode on file for X — check the Sender Pincode"), consignor GSTIN (if empty), payment mode.
  Clearing the text clears the client.
- Payment mode: PAID / TO_PAY segmented choice — **only when no client is picked**.
- Consignor Name *.
- Sender Pincode * (6 digits; defaults to the operating branch's pincode, as today) and, on the
  same row, Parcel Type *: Doc / Parcel segmented (default Parcel), each with its lock.
- Consignor Address (multi-line, optional; sent as consignor name when blank, as web).
- A muted line under the batch says the payment mode ("Payment: TBB (from client)").
- Every field except Consignor Address has a lock. Batch fields start locked.

**This parcel area** (header "THIS PARCEL"):
- One row: Shipment No (optional, shows "Auto", max 30; never kept; scan icon opens the app's
  barcode scanner to fill it), Pieces * (digits, default 1), Weight g * — **grams**, as web; sent as kg.
- Consignee Name *: free text; while typing, a list under the field suggests business customers
  (name · payment mode · pincode) plus "Use "<text>" as typed"; picking one fills name, address,
  phone, receiver pincode.
- One row: Receiver Pincode * (6 digits; looks up the pincode's areas, uses the primary area for
  freight; shows the place name in green under the value, e.g. "✓ Chandrapur", or
  "No areas found for this pincode.") and Phone * (10-digit, strips +91 / leading 0).
- Address * (multi-line).
- Declared Value (₹) *.
- Invoices (optional): rows of Invoice No + Value with a ⊕ to add a row and ✕ to remove one;
  values add up into Declared Value.
- E-Way Bill block, only when Declared Value is above the company threshold (Company Settings →
  E-Way Bill mandatory value): E-Way Bill No, Invoice Date (default today), HSN Code (required when
  no E-Way Bill No), Consignor GSTIN, Consignee GSTIN, inside a yellow box headed "Above ₹<threshold> ·
  E-Way Bill needed. Blank number = made after booking." Same validation rules as web
  (`quick-booking-gst.util.ts`); the rule's message shows in red under the block.
- Service * — **auto-picked when only one service type is active** (prod on 2026-12-20: only
  Standard, 3 days, is active; Same Day, Express, Economy are inactive). Then no picker shows: the
  bottom bar reads "Standard · 3 days · ₹412" once priced. Only active service types are priced.
  When two or more are active, one card per service shows name, delivery days and price (or
  "Not available to <pincode>" with the reason), and the previous choice is kept if still priced,
  else the first priced one is chosen. Before the price inputs are filled the bar reads
  "Enter the receiver pincode, pieces and weight to see the price"; while pricing,
  "Calculating price…".
- Every parcel field except Shipment No has a lock toggle (invoice rows share one lock).

**Bottom bar** (sticky): service line ("Standard · 3 days" on the left, price on the right), then a
small outlined **Book** and a wide primary **Book and print**. While submitting both show progress
and ignore taps. Tapping with fields missing does not grey out: it shows "Required: …" and moves
focus to the first missing field. Without the shipment-create permission the bar says so instead.

After a booking: a dark snackbar "<number> booked" with **Reprint** (opens the shipment copy).

## Web functions and where they went

| Web Quick Booking | App |
|---|---|
| Credit Client type-ahead | Same; optional, PAID / TO_PAY when blank |
| Consignor name, sender pincode, consignor address, Document / Parcel | Batch area |
| Lock per field, Unlock all | Lock icon in each field, Unlock all in Batch header |
| Shipment No | Same, plus scan |
| Pieces, weight (g) | Same |
| Consignee with TBB suggestions | Same, suggestion list under the field |
| Receiver pincode + area lookup | Same, place name shown |
| Address, phone | Same |
| Declared value, invoice rows | Same |
| E-Way Bill block above threshold | Same, yellow box |
| Service tiles with prices | Auto-picked when one is active; cards when 2+ |
| Book, Book & Print | Sticky bottom bar |
| Enter → next field, Ctrl+Enter | Keyboard Next / Done |
| Book as branch / hub | Not in app (always the session's branch) |
| Bulk upload link | Not in app |

## Pricing

Differs from web on purpose: the app already prices through the server's `POST /api/v1/shipments/preview`
(`BookingRepository.preview`), which returns the exact net amount the booking will charge, so the
web's local estimate maths is not copied. Debounced 500 ms after any input that affects price
(client, payment mode, sender / receiver pincode, area, pieces, weight, declared value, parcel type):
one preview per active service type (only Standard on prod), with that service's id. The price shown
is `charges.netAmount`. A preview error shows its server message for that service. A server without
the preview endpoint (no net amount) shows "Price is set on booking" and still lets the user book,
as the current screen does. Only the latest round of previews counts; older answers are dropped.

## Book

Validation as web: list missing required fields in one message ("Required: Consignee Name, Phone.").
Request body as web `book()`: one item (Document / Parcel, quantity = pieces, weight kg, declared
value, HSN when given), `shipmentType` DOCUMENT / NON_DOCUMENT, `deliveryType: DOOR`,
`invoiceValue = declaredValue`, `invoiceNumber` = joined invoice numbers (max length as web),
gst + ewayBill blocks as web, `businessCustomerId` when a client is picked, `pickupId` when the
draft came from a pickup.

On success: snackbar with Print; Book & Print opens the shipment copy (`openShipmentCopy`, same as
web's printed copies). Then reset: clear every unlocked field; Shipment No and E-Way Bill No / HSN
always clear; GSTINs follow their party's lock; rates clear and recalc; focus goes to the first
unlocked field. Errors: field errors joined, 4xx message, "Insufficient wallet balance — recharge
the wallet or use another payment mode.", else "Could not book this shipment."

## Book from pickup (vendor)

`pickups_page.dart` keeps pre-filling the draft: consignor name, mobile, address, sender pincode,
pieces, weight (kg → shown as grams), and `pickupId` (no UI, sent on book). After that booking the
pickup link clears.

## Removed

- 4-step wizard, Charges / Summary steps, photo fill, item dimensions, extra charges, delivery type,
  remarks, area picker in `booking_page.dart`; `photo_details.dart` if nothing else uses it.
- `booking_done_page.dart` and its route `/bookings/done/:id`, if nothing else uses them.
- Draft fields no longer set are removed from `BookingDraft` and its JSON.

## Left to the builder

- Widget split inside `booking_page.dart`, reuse of `core/widgets/ui.dart`.
- Exact colours (follow app theme; Batch card uses the primary tint like the web's pink).
- Tests: draft/lock/reset logic, payment mode from client default, estimate maths, GST/E-Way rules,
  request body; one widget test that a booking clears unlocked fields and keeps locked ones.
