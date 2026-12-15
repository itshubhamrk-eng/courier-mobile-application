# Manifest Create like the web Hub Manifest Creation — design

**Status:** awaiting approval · **App:** Courier Pro (`courier-mobile-application`) · mobile only, no backend change.

## Why
The user wants the mobile **Manifest Create** screen to work like the web page
Hub Operations > Manifest Creation (`frontend/src/app/features/hub-operations/hub-manifest.ts`
in `courier-management-backend`), for **every user** (hub and branch).

## What changes (mobile `new_loading_sheet_page.dart` + repository)

1. **Stock list first.** Opening the screen loads every shipment waiting at the user's branch/hub
   (`GET /api/v1/shipments`, `currentLocationId=<branch>`, `status=BOOKED,READY_FOR_MANIFEST`,
   `flowType=STANDARD`, no `unassignedDeliveryBranch` filter). There's no destination step first.
   Header line: "N waiting" (or "X of N match" while typing).
2. **Rows** show shipment no. (plus "Next stop: <name>" when the shipment is already routed),
   receiver name and phone, to city, qty, actual weight. Tap toggles the tick; there's a Select all / Clear all.
3. **Scan / type box + Add** (camera button kept): typing filters the list. Add or Enter picks
   an exact shipment-no./AWB match, or the only match. The picked row is ticked and moved to the top.
   If there's no match, the app looks the number up and says why ("PUN-26-1041 is dispatched and not waiting here").
4. **"This manifest" panel** (below the list on phone):
   - count of ticked shipments + total actual weight;
   - **Delivery Vendor \***: one searchable picker of every other hub, CP, branch and vendor,
     labelled "<name> — <city> · Hub/CP/Branch/Vendor";
   - **Driver name \*** (max 120), **Driver contact no. \*** (`^[0-9+\- ]{7,20}$`);
   - **Vehicle \*** (`GET /api/v1/vehicles?activeOnly=true`, hired ones labelled "— Hired");
   - **Hired Vehicle** link (only for COMPANY_ADMIN, BRANCH_MANAGER or VEHICLE_CREATE): vehicle no. \*,
     description. `POST /api/v1/vehicles/hired` with type `OTHER`, then it's selected. When a hired vehicle is
     selected, there's an optional **Vehicle charge** that resets when the vehicle changes;
   - **Create manifest (N)** button.
5. **Wrong lane** (web rule): a ticked shipment already routed (`nextLocationId ?? deliveryBranchId`)
   to somewhere other than the chosen Delivery Vendor blocks Create: "PUN-26-1041, … are headed elsewhere".
6. **Create body:** `bookingBranchId`, `deliveryBranchId`, `deliveryMode: BRANCH_DELIVERY`,
   `destinationCity: null`, `shipmentIds`, `hubTransfer = destination is a HUB`, `flowType: STANDARD`,
   `driverName`, `driverMobile`, `vehicleId`, `hireCharge` (only for hired), `outScannedShipmentIds`.
   On success: "Manifest LS-… created. Dispatch it from Manifest Dispatch." Then the list reloads.

## Kept as is
- Camera scan, **Scan every piece**, the out-scan on create and its warning and retry dialogs. The scan session now
  works against the whole stock list instead of a per-destination list.
- Shipment number shown everywhere.

## Removed
- The To hub / To branch / next-stop switch and the destination-first flow. `LoadingMode` goes, or is only used internally.
- Remarks: the web page has none. *My call; easy to keep if wanted.*

## My calls (check these)
- Driver and vehicle are **required**, as on web, even though the backend only requires them at dispatch.
- On phone, the panel sits under the list and the Create button stays fixed at the bottom.
- The list is capped at the server's page size, which is the same as web's `ALL_ROWS`.
- Editing an existing manifest (web `?edit=`) is out of scope.

## Done when
`flutter analyze` is clean, all tests pass with new tests for loading the stock, the wrong lane, driver and vehicle validation, the hired
vehicle and the create body, screenshots are regenerated and sent, and a prod APK is built.
