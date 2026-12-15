# Manifest Create, web layout — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the mobile Manifest Create screen work like the web Hub Operations > Manifest Creation page, for every user.

**Architecture:** The data layer gains a stock query, a lane rule, vehicle hiring and a richer create body (Task 1). The page is then rebuilt around the stock list and a "This manifest" panel, keeping the camera scan and out-scan (Task 2). Last come the screenshots and a full check (Task 3).

**Tech Stack:** Flutter, Riverpod, Dio (`ApiClient`), flutter_test with `test/support/fakes.dart`.

**Spec:** `docs/superpowers/specs/2026-12-15-manifest-create-web-layout-design.md` (approved). Web reference: `courier-management-backend` `origin/main:frontend/src/app/features/hub-operations/hub-manifest.ts`.

## Global Constraints

- Mobile only. No backend change. Branch `feat/manifest-create-web-layout`.
- Show the shipment number everywhere (`displayNo`); never show an AWB.
- Stock query: `GET /api/v1/shipments` with `currentLocationId=<branch>`, `status=[BOOKED, READY_FOR_MANIFEST]`, `flowType=STANDARD`, `size=500`, `sort=createdDate,asc`, and no `unassignedDeliveryBranch`.
- Create body: `bookingBranchId`, `deliveryBranchId`, `deliveryMode: 'BRANCH_DELIVERY'`, `destinationCity: null`, `shipmentIds`, `hubTransfer` (true only when the destination branch type is `HUB`), `flowType: 'STANDARD'`, `driverName` (trimmed), `driverMobile` (trimmed), `vehicleId`, `hireCharge` (only when the selected vehicle is hired and a charge was entered), and `outScannedShipmentIds` (only if not empty).
- Validation: driver name is required, has a non-blank character and is at most 120 characters. Driver mobile must match `^[0-9+\- ]{7,20}$`. Vehicle and destination are required.
- Hired vehicle: `POST /api/v1/vehicles/hired` `{vehicleNumber, vehicleType: 'OTHER', remarks}`, where the vehicle number is required and at most 30 characters, and the description is at most 500. Only shown when `session.roles` contains `COMPANY_ADMIN` or `BRANCH_MANAGER`, or `session.can('VEHICLE_CREATE')`.
- Destination labels: `"<branch.label> · Hub|CP|Branch|Vendor"` (types `HUB`, `CP`, `BRANCH`, `PICKUP_DELIVERY_PARTNER`; anything else shows "Branch"). The user's own branch is excluded.
- Copy, exact:
  - stock line: `"N waiting"`, and `"X of N match"` while typing;
  - empty list: `"Nothing waiting. Every shipment here is already on a manifest or DRS."`;
  - create button: `"Select shipments first"` with nothing ticked, else `"Create manifest (N)"`;
  - success: `"Manifest <number> created. Dispatch it from Manifest Dispatch."`;
  - wrong lane: `"<no>, <no>, <no> and K more are headed elsewhere. Untick them or choose their next stop."`.
- Keep the camera scan, "Scan every piece", the out-scan on create, and the warning and retry dialogs from `d900b54`.
- Commit trailer: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- A scanned code that isn't in stock: look it up (`ShipmentRepository` by number) and say its status, e.g. "PUN-26-1041 is dispatched and not waiting here." If the lookup fails: "No shipment found for <code>." Test in Task 2.
- Changing the vehicle clears the hire charge, so the charge never goes to a non-hired vehicle. Test in Task 2.
- Create twice: the button is disabled while saving, so only one POST is sent per tap burst. Test in Task 2.
- A stock load that fails shows a retry and keeps what's already ticked. Test in Task 2.
- A user without hire permission sees no Hired Vehicle link. Test in Task 2.

---

### Task 1: Data layer

**Files:**
- Modify: `lib/features/shipments/data/shipment_models.dart` (`ShipmentSummary` gains `actualWeight`, a `num?` from `actualWeight`).
- Modify: `lib/features/thc/data/thc_repository.dart` (`Vehicle` gains `hired`, a `bool` from `hired`, default false; label appends `" — Hired"` when hired. Add `Future<Vehicle> addHiredVehicle({required String number, String? description})`).
- Modify: `lib/features/loading_sheet/data/loading_sheet_repository.dart`.
- Test: `test/loading_sheet_test.dart`.

**Interfaces (Produces):**
- `Future<List<ShipmentSummary>> stock({required String branchId})`.
- `Future<LoadingSheet> create({required String branchId, required Branch destination, required List<String> shipmentIds, required String driverName, required String driverMobile, required String vehicleId, num? hireCharge, List<String> outScannedShipmentIds = const []})`.
- `String? fixedStop(ShipmentSummary s)` returns `s.nextLocationId ?? s.deliveryBranchId`.
- `List<ShipmentSummary> wrongLane(Iterable<ShipmentSummary> picked, String? destinationId)`: shipments whose fixedStop is non-null and differs from the destination. Empty when `destinationId` is null.
- `String destinationKind(String? branchType)` returns Hub, CP, Branch or Vendor.
- `bool validDriverMobile(String v)` and `String? driverNameError(String v)`.
- `bool canAddVehicle(Session? s)`.
- Remove `LoadingMode`, the `eligible(...)` method and `loadingIneligibility`, and delete their tests.

- [ ] **Step 1: Failing tests.** `stock sends the web query` checks the path and query values above, with no `unassignedDeliveryBranch`. `create sends driver, vehicle, hubTransfer only for HUB` checks two calls (HUB destination gives `hubTransfer: true`; BRANCH gives `false`). `hireCharge omitted when null`. `wrongLane flags routed-elsewhere only`: unrouted is free, routed to the destination is free, routed elsewhere is flagged. `validDriverMobile`: `9876543210` true, `+91 98765-43210` true, `12ab` false, `123456` false. `driverNameError('  ')` is non-null. `destinationKind('PICKUP_DELIVERY_PARTNER') == 'Vendor'`. `Vehicle.fromJson hired`. `addHiredVehicle posts OTHER`.
- [ ] **Step 2:** `flutter test test/loading_sheet_test.dart` fails.
- [ ] **Step 3:** Implement the interfaces above.
- [ ] **Step 4:** `flutter test test/loading_sheet_test.dart` passes. `flutter analyze` reports errors only in `new_loading_sheet_page.dart`; Task 2 fixes them.
- [ ] **Step 5:** Commit `feat(manifest): stock query, lane rule, driver/vehicle create body, hired vehicle`.

### Task 2: Rebuild `NewLoadingSheetPage`

**Files:**
- Modify: `lib/features/loading_sheet/presentation/new_loading_sheet_page.dart`. Split the panel into `lib/features/loading_sheet/presentation/manifest_panel.dart` if the page goes over about 600 lines.
- Test: `test/loading_sheet_test.dart` (widget tests that use the existing fakes).

**Interfaces (Consumes):** everything from Task 1, plus `ManifestScanSession.onCode(raw, stock)` (pass the whole stock list), `manifestScannerProvider`, `everyPieceKey`, `branchDirectoryProvider`, `vehiclesProvider`.

Layout, top to bottom (phone):
1. Scan field `scanDecoration('Scan or type shipment no.', onScan: camera)` with an **Add** button. Typing filters by shipment no. or AWB, case-insensitively. Enter or Add picks the exact match or the only match, ticks it and moves it to the top, then clears the field. A snackbar says `"<no> added to manifest."` or `"<no> is already on this manifest."`.
2. The "Scan every piece" switch, gated as today.
3. The stock line, then rows. A row shows `displayNo` in bold, plus `"Next stop: <branch label>"` when `fixedStop` is set; receiver name and phone; to city; `"<qty> pkg · <actualWeight> kg"`. Rows have a checkbox and Select all / Clear all for the visible rows.
4. The "This manifest" card:
   - count, and total actual weight (show "—" if any ticked weight is null);
   - Delivery Vendor: a searchable picker (bottom sheet with a search field) titled `Delivery Vendor *`;
   - Driver name, Driver contact no. and the Vehicle dropdown;
   - the Hired Vehicle link opening an inline form with Vehicle no. * and Description, plus Save and Cancel buttons;
   - Vehicle charge, shown only when the selected vehicle is hired.
5. The fixed bottom bar keeps the counts plus the Create button. Errors show under their fields once a create has been tried.

- [ ] **Step 1: Failing widget tests:**
  - `opens on stock list with N waiting`;
  - `typing filters and Add ticks and moves to top`;
  - `unknown code looks up status`;
  - `create blocked until destination, driver, mobile, vehicle valid`;
  - `wrong lane blocks create with message`;
  - `hired vehicle saved and selected; charge cleared on vehicle change`;
  - `no Hired Vehicle link without permission`;
  - `create posts full body once and shows success, list reloads`;
  - `stock load failure shows retry`;
  - `camera scan in every-piece mode still records out scan` (adapt the existing test).
- [ ] **Step 2:** Run them; they fail.
- [ ] **Step 3:** Implement. Remove the mode switch and Remarks. Keep the d900b54 create recovery: the not-recorded warning, the short-note retry and the lost-create wording.
- [ ] **Step 4:** `flutter analyze` is clean and `flutter test` passes in full.
- [ ] **Step 5:** Commit `feat(manifest): web-style Manifest Create — stock list, delivery vendor, driver, vehicle`.

### Task 3: Screenshots and wrap-up

**Files:** `test_screenshots/screens_test.dart` (fake `/api/v1/vehicles` with one hired vehicle, stock with `actualWeight`, and the branch directory with a vendor).

- [ ] **Step 1:** Update the harness so `13_new_loading_sheet` shows the stock list with two ticked and the panel filled. Add `13b_new_loading_sheet_panel` scrolled to the panel.
- [ ] **Step 2:** Run `flutter test test_screenshots/screens_test.dart --update-goldens`; it passes. Look at both images.
- [ ] **Step 3:** `flutter analyze` is clean and `flutter test` passes in full. Commit `test: screenshots for web-style Manifest Create`.
