# Manifest Create: camera scan that also counts as out-scan

Date: 2026-12-15. Repos: `itshubhamrk-eng/courier-mobile-application` (Courier Pro) and
`itshubhamrk-eng/courier-management-backend` (prod: `vendor.amazinglpl.com`).

## Why

Hub staff today build a manifest (pick or scan shipments one camera-open at a time), then open
Quick Scan → Out Scan and scan every shipment again before the server lets a hub manifest
dispatch. One scan should do both: put the shipment on the manifest and record its out-scan.

## Goals

- Manifest Create keeps the camera open and takes label after label, with ✓ / ✗ and a reason per code.
- A shipment **scanned** on Manifest Create is out-scanned against the new manifest in the same
  server call as the manifest itself: all or nothing.
- Two piece modes, picked with a **"Scan every piece"** switch on the screen:
  - off: one label of a shipment (AWB, shipment number, tracking link or any `AWB-00n`) is enough;
  - on: a shipment counts as out-scanned only when every `AWB-001…AWB-00n` label has been scanned.

## Non-goals

- Bluetooth label printing (parked).
- Web console changes (it can use the new field later).
- Changing Quick Scan; it stays as the way to out-scan anything not scanned at create time.

## Anti-goals

- A shipment ticked by hand or by "Select all" must never count as out-scanned: out-scan means
  someone physically scanned the parcel.
- A manifest must never end up recorded as out-scanned when the server did not record it
  (e.g. new APK against an old server).

## Decided

- **Approach B (user's pick):** the backend records the out-scans inside manifest create.
  Considered and not taken: A, app makes the manifest and then calls the existing
  `/hub-operations/out-scan` (no backend change, but a dropped network between the two calls
  leaves a half-done result). Scanning straight into out-scan is impossible: out-scan needs
  the manifest to exist.
- **Backend is `courier-management-backend`** (confirmed by user), not `courier-service`.
- Both piece modes, chosen per screen with the switch.

## Backend (`courier-management-backend`)

- `CreateManifestRequest` gets optional `outScannedShipmentIds: List<UUID>` (and the command
  carries it). Omitted or empty = today's behaviour exactly.
- In `ManifestServiceImpl.create`, same transaction, after the shipments are attached:
  - every id must also be in `shipmentIds`, else `BusinessRuleException` (400) and nothing is saved;
  - the caller must hold `HUB_OUT_SCAN`, else 403 and nothing is saved;
  - for each id, record a `HubOutScan` row (manifest, shipment, hub = booking branch, scanned by
    the caller, now) and audit `HUB_OUT_SCANNED`, the same as `HubOperationsServiceImpl.outScanOne`.
- Manifest owns a new port (e.g. `HubOutScanRecordPort` next to `HubOutScanCheckPort`);
  `modules/crossing` supplies the adapter, so Manifest still never touches Crossing's entities.
- `ManifestResponse` gets `outScannedCount` (rows in the out-scan ledger for this manifest), so
  the app can tell that the server really recorded them. The server ignores unknown request
  fields (`JacksonConfig` disables `FAIL_ON_UNKNOWN_PROPERTIES`), so an old server would drop
  the new field silently; this count is how the app notices.
- No new table; no Flyway migration expected.
- Tests: create with out-scan ids records ledger rows and then dispatch passes for a hub
  manifest; id not in `shipmentIds` → 400 and no manifest; no `HUB_OUT_SCAN` → 403 and no
  manifest; omitted field → unchanged behaviour.

## App (Courier Pro, `new_loading_sheet_page.dart`)

- Camera button opens `ScannerPage.scanMany` (camera stays open). Each code goes through the
  existing `_addByAwb` check, with the answer shown over the camera.
- The page keeps a per-shipment `PackageTally` for scanned shipments (reuse
  `quick_scan/data/package_tally.dart`).
- "Scan every piece" switch, remembered on the phone; default off.
- Each row shows whether it is scanned (and n of N pieces when the switch is on), so staff can
  see which ones will be out-scanned.
- On Create, `outScannedShipmentIds` = shipments scanned (off), or scanned with every piece
  (on). Shipments ticked by hand go on the manifest only.
- Every-piece mode with pieces missing: the shipment goes on the manifest but not in the
  out-scan list. If the user holds Manage Hub Exceptions they may instead record a short note
  (as in Quick Scan): the shipment is then out-scanned and a SHORT exception raised after create.
- The out-scan list is sent only if the user holds `HUB_OUT_SCAN`; otherwise scanning just
  selects, as today.
- After create, if `outScannedCount` is missing or lower than what was sent, the app says the
  out-scan was not recorded and points to Quick Scan.
- Create stays not-idempotent: the existing lost-answer handling is unchanged.

## Release order

1. Backend PR merged, then deployed to prod by the user over SSH.
2. Then the APK (against `https://vendor.amazinglpl.com`).

## Left to the builder

- Exact wording of messages, the switch's place on the screen, row badges.
- Whether a non-hub booking branch may send the list (my call: allowed; the ledger is only
  checked at dispatch for hub manifests, so it is harmless).
