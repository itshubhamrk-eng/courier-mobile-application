# Manifest Create Scan = Out-Scan Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Shipments scanned with the camera on Manifest Create are out-scanned in the same server call that creates the manifest.

**Architecture:** Backend `POST /api/v1/manifests` takes optional `outScannedShipmentIds` and records `HubOutScan` rows in the create transaction through a new Manifest-owned port that Crossing implements; the create response carries `outScannedCount`. The app keeps the camera open (`ScannerPage.scanMany`), tracks scanned pieces in a pure `ManifestScanSession`, and sends the scanned ids.

**Tech Stack:** Spring Boot 3 / JPA / Mockito (backend); Flutter + Riverpod + Dio (app).

**Spec:** `docs/superpowers/specs/2026-12-15-manifest-scan-outscan-design.md`

## Global Constraints

- Backend repo: `itshubhamrk-eng/courier-management-backend`. Work in a fresh worktree from `origin/main` (branch `feat/manifest-create-outscan`); never touch `/Users/softech/software/courier-management-backend` (user's uncommitted edits).
- App repo: `/Users/softech/software/courier-mobile-application`, branch `feat/manifest-scan-outscan`.
- Omitted/empty `outScannedShipmentIds` = today's behaviour exactly.
- Permission code: `HUB_OUT_SCAN` (app: `Permissions.hubOutScan`); short note needs `HUB_EXCEPTION_MANAGE` (app: `Permissions.hubExceptionManage`).
- Hand-ticked / "Select all" shipments are never in the out-scan list.
- No Flyway migration.
- Release order: backend deployed to prod first, then the APK (`--dart-define=API_BASE_URL=https://vendor.amazinglpl.com --dart-define=APP_ENV=prod`, each flag written out; check with `strings`).

## Review Focus

1. Old prod server (field ignored, `outScannedCount` null) — app must warn, not claim out-scan. Test in Task 6.
2. Shipment scanned, then unticked by hand — must drop out of the out-scan list. Test in Task 5.
3. "Scan every piece" toggled after some scans — list recomputed from tallies, not frozen. Test in Task 5.
4. User without `HUB_OUT_SCAN` scans — list not sent, create succeeds as today. Test in Task 6.
5. Out-scan id not in `shipmentIds` or caller lacks permission — whole create refused, no manifest saved. Tests in Task 2.

---

## Backend

### Task 1: Record port and Crossing adapter

**Files:**
- Create: `backend/src/main/java/com/courier/modules/manifest/domain/HubOutScanRecordPort.java`
- Create: `backend/src/main/java/com/courier/modules/crossing/infrastructure/HubOutScanRecordAdapter.java`
- Modify: `backend/src/main/java/com/courier/modules/crossing/domain/HubOutScanRepository.java`
- Test: `backend/src/test/java/com/courier/modules/crossing/infrastructure/HubOutScanRecordAdapterTest.java`

**Interfaces:**
- Produces:
  - `void HubOutScanRecordPort.record(UUID manifestId, String manifestNumber, UUID hubBranchId, List<UUID> shipmentIds, UUID scannedBy)`
  - `int HubOutScanRecordPort.countScanned(UUID companyId, UUID manifestId)`
  - `long HubOutScanRepository.countByCompanyIdAndManifestId(UUID companyId, UUID manifestId)`

- [ ] **Step 1: Write failing tests** (Mockito, like `HubOperationsServiceImplTest`)
  - `recordSavesOneRowPerShipmentAndAudits`: two ids → `hubOutScanRepository.save` called twice with matching `manifestId`, `shipmentId`, `hubBranchId`, `scannedBy`; `auditService.record(AuditAction.HUB_OUT_SCANNED, "Shipment", id, map containing manifestId, manifestNumber, hubBranchId)` per id.
  - `countScannedReadsRepository`: repo returns 3 → `countScanned` returns 3.
- [ ] **Step 2: Run** `cd backend && ./mvnw -q test -Dtest=HubOutScanRecordAdapterTest` — expect compile failure.
- [ ] **Step 3: Implement** port (javadoc mirrors `HubOutScanCheckPort`: consumer owns it) and `@Component` adapter; `scannedAt = Instant.now()`; companyId is stamped by `CompanyEntityListener`.
- [ ] **Step 4: Run** same command — PASS.
- [ ] **Step 5: Commit** `feat(manifest): port to record hub out-scans from manifest create`

### Task 2: Create accepts `outScannedShipmentIds`

**Files:**
- Modify: `manifest/api/dto/CreateManifestRequest.java` (add last: `@Schema(description = "Shipments physically scanned while creating; recorded as hub out-scans. Must be a subset of shipmentIds. Needs HUB_OUT_SCAN.") List<UUID> outScannedShipmentIds`)
- Modify: `manifest/application/command/CreateManifestCommand.java` (add last component `List<UUID> outScannedShipmentIds`; the existing 12-arg canonical call sites become the new canonical with `null`; keep all existing convenience constructors working by passing `null`)
- Modify: `manifest/api/ManifestMapper.java:27` (pass it through)
- Modify: `manifest/application/ManifestService.java`, `ManifestServiceImpl.java` (constructor gains `HubOutScanRecordPort hubOutScanRecord` after `hubOutScanCheck`)
- Test: `backend/src/test/java/com/courier/modules/manifest/application/ManifestServiceImplTest.java` (add `@Mock HubOutScanRecordPort hubOutScanRecord`, pass to constructor)

**Interfaces:**
- Consumes: Task 1 port.
- Produces: `int ManifestService.outScannedCount(UUID manifestId)` (`@PreAuthorize("hasAuthority('MANIFEST_READ') or hasAuthority('MANIFEST_CREATE')")`, delegates to `countScanned(requireCompany(), manifestId)`).

- [ ] **Step 1: Write failing tests**
  - `createRecordsOutScansForScannedShipments`: principal with authority `HUB_OUT_SCAN`; ids `[s1,s2]`, out `[s1]` → `verify(hubOutScanRecord).record(created.getId(), created.getManifestNumber(), BOOKING_BRANCH, List.of(s1), CALLER)`.
  - `createRefusesOutScanNotOnManifest`: out `[s3]` → `BusinessRuleException` message `"Out-scanned shipments must be on this manifest."`; `verify(manifestRepository, never()).save(any())`.
  - `createRefusesOutScanWithoutPermission`: principal without `HUB_OUT_SCAN` (default setUp principal) and out `[s1]` → `AccessDeniedException` message `"Hub Out Scan permission is needed to out-scan while creating."`; no save.
  - `createWithoutOutScanListNeverRecords`: null list and empty list → `verifyNoInteractions(hubOutScanRecord)`.
- [ ] **Step 2: Run** `./mvnw -q test -Dtest=ManifestServiceImplTest` — FAIL.
- [ ] **Step 3: Implement** in `create`: both checks right after the existing empty-shipment check (before anything is saved). Permission check reads `SecurityContextHolder.getContext().getAuthentication().getAuthorities()` for `"HUB_OUT_SCAN"` (same meaning as `@PreAuthorize hasAuthority`). After the attach loop, if the list is non-empty: `hubOutScanRecord.record(saved.getId(), saved.getManifestNumber(), command.bookingBranchId(), distinct ids, SecurityUtils.requireCurrentUser().userId())`.
- [ ] **Step 4: Run** same — PASS; then `./mvnw -q test -Dtest='Manifest*Test'` — PASS.
- [ ] **Step 5: Commit** `feat(manifest): out-scan scanned shipments inside manifest create`

### Task 3: `outScannedCount` on the create response

**Files:**
- Modify: `manifest/api/dto/ManifestResponse.java` (add last: `@Schema(description = "Hub out-scans recorded for this manifest; set on create only") Integer outScannedCount`)
- Modify: `manifest/api/ManifestMapper.java:45` (existing `toResponse(m, aggregate)` passes `null`; add `toResponse(Manifest m, ManifestShipmentAggregate aggregate, Integer outScannedCount)`)
- Modify: `manifest/api/ManifestController.java:68` (create uses `manifestService.outScannedCount(created.getId())`)
- Fix any other `new ManifestResponse(` call sites (`git grep -n "new ManifestResponse("`).
- Test: the existing manifest controller/web test if present, else add `ManifestControllerTest.createReturnsOutScannedCount` (MockMvc slice, service mocked to return 2 → `$.data.outScannedCount == 2`).

- [ ] **Step 1: Write failing test** as above.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `./mvnw -q test` (whole suite) — PASS.
- [ ] **Step 5: Commit** `feat(manifest): report out-scans recorded on create`

### Task 4: Backend PR

- [ ] Push `feat/manifest-create-outscan`, open PR to `main` on `itshubhamrk-eng/courier-management-backend` with the spec link and deploy note (no migration; backend before APK).

## App

### Task 5: `ManifestScanSession` (pure logic)

**Files:**
- Create: `lib/features/loading_sheet/data/manifest_scan_session.dart`
- Test: `test/manifest_scan_session_test.dart`

**Interfaces:**
- Consumes: `PackageTally` (`lib/features/quick_scan/data/package_tally.dart`), `matchesScan`, `ShipmentSummary` (`numberOfPackages` for quantity), `ScanFeedback` (`lib/core/widgets/scanner_page.dart`).
- Produces:
  - `class ManifestScanSession { bool everyPiece; ScanFeedback onCode(String raw, List<ShipmentSummary> eligible); bool isScanned(String shipmentId); PackageTally? tallyOf(String shipmentId); List<String> outScanIds(Set<String> selected); List<PackageTally> incomplete(Set<String> selected); void forget(String shipmentId); }`
  - `onCode` returns the matched shipment id via `String? lastAddedId` so the page can add it to `_selected`.

- [ ] **Step 1: Write failing tests**
  - single mode: one label of a 3-piece shipment → `outScanIds({'s1'}) == ['s1']`.
  - every-piece: `A-001`,`A-002` of 3 → `outScanIds` empty, `incomplete` has it; after `A-003` → `['s1']`.
  - toggling `everyPiece` after scans recomputes `outScanIds` (Review Focus 3).
  - hand-ticked id `s2` in `selected` but never scanned → not in `outScanIds`.
  - scanned id removed from `selected` → not in `outScanIds` (Review Focus 2).
  - code not in `eligible` → `ScanFeedback(ok: false)` with message `'<code> is not eligible for this manifest.'`; same piece twice → ok:false `'Already scanned.'`.
- [ ] **Step 2: Run** `flutter test test/manifest_scan_session_test.dart` — FAIL.
- [ ] **Step 3: Implement.** In single mode any matching label marks the shipment scanned; in every-piece mode delegate to `PackageTally.scan`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(manifest): track scanned shipments and pieces on Manifest Create`

### Task 6: Repository, page wiring, switch

**Files:**
- Modify: `lib/features/loading_sheet/data/loading_sheet_repository.dart` (`LoadingSheet.outScannedCount` `int?` from `outScannedCount`; `create(..., List<String> outScannedShipmentIds = const [])` sends the key only when non-empty)
- Modify: `lib/features/loading_sheet/presentation/new_loading_sheet_page.dart`
- Test: `test/loading_sheet_test.dart`

**Interfaces:**
- Consumes: Task 5 session; `quickScanAccessProvider` (`outScan`, `raiseException`); `QuickScanRepository.raiseShort`; `secureStoreProvider` (key `manifest_scan_every_piece`, `'1'`/`'0'`).

- [ ] **Step 1: Write failing tests**
  - repo: `create` with ids sends `outScannedShipmentIds`; without → key absent; parses `outScannedCount`.
  - widget: user with `HUB_OUT_SCAN` scans `A` (fake scanner `onCode`), ticks `B` by hand, creates → request has `outScannedShipmentIds == [idA]`, `shipmentIds` has both.
  - widget: user without `HUB_OUT_SCAN` → key absent (Review Focus 4).
  - widget: response without `outScannedCount` after sending 1 → warning text `'The out scan was not recorded. Out scan these shipments in Quick Scan.'` (Review Focus 1).
  - widget: every-piece on, shipment short, user has exception permission, enters note → id included and `raiseShort` called once after create; user without it → id excluded, info `'Not all pieces scanned: <AWB> goes on the manifest without out scan.'`.
- [ ] **Step 2: Run** `flutter test test/loading_sheet_test.dart` — FAIL.
- [ ] **Step 3: Implement.** Camera button → `ScannerPage.scanMany(context, title: 'Scan shipments', onCode: …)`; typed entry still uses `_addByAwb`. Switch "Scan every piece" under the scan field, loaded/saved through `SecureStore`. Row subtitle shows `Scanned` or `Scanned 2 of 3`. Unticking a row calls `session.forget`. Lost-answer handling on create unchanged.
- [ ] **Step 4: Run** `flutter analyze && flutter test` — all PASS.
- [ ] **Step 5: Commit** `feat(manifest): camera scan on Manifest Create also out-scans`

### Task 7: App PR and APK

- [ ] Push `feat/manifest-scan-outscan`, open PR on `itshubhamrk-eng/courier-mobile-application`.
- [ ] After the user deploys the backend: build the prod APK, verify the URL with `unzip -p <apk> lib/arm64-v8a/libapp.so | strings | grep amazinglpl`, copy to `/Users/softech/software/apk/courier-pro-prod-<sha>-<date>.apk`.
