import 'dart:async';
import 'dart:io';

import 'package:branch_ops/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// Opens every page with sample data on a normal phone and on a small phone with large
/// text. A page that overflows or throws fails here.
const _perms = [
  'DASHBOARD_READ',
  'SHIPMENT_CREATE',
  'SHIPMENT_READ',
  'SHIPMENT_PRINT',
  'MANIFEST_CREATE',
  'MANIFEST_READ',
  'MANIFEST_DISPATCH',
  'MANIFEST_RECEIVE',
  'HUB_IN_SCAN',
  'HUB_OUT_SCAN',
  'DELIVERY_ASSIGN',
  'DELIVERY_READ',
  'DELIVERY_DELIVER',
  'DELIVERY_UPLOAD',
  'WALLET_READ',
  'WALLET_RECHARGE',
];

const _wallet = {
  'walletNumber': 'WAL-PUN-001',
  'branchId': 'branch-1',
  'branchCode': 'PUN',
  'branchName': 'Pune Shivajinagar',
  'status': 'ACTIVE',
  'availableBalance': 12500.5,
  'holdBalance': 400,
  'totalBalance': 12900.5,
  'todayCredit': 5000,
  'todayDebit': 1240,
  'monthCredit': 84000,
  'monthDebit': 71500,
  'lastRechargeAmount': 5000,
  'lastRechargeAt': '2026-12-22T10:15:00Z',
};

Map<String, dynamic> _shipment(int i, String status) => {
  'id': 's$i',
  'shipmentNumber': 'PUN-26-10$i',
  'trackingNumber': 'AWB10$i',
  'status': status,
  'bookingDate': '2026-12-22',
  'createdDate': '2026-12-22T09:00:00Z',
  'expectedDeliveryDate': '2026-12-25',
  'fromCity': 'Pune',
  'toCity': 'Chandrapur',
  'senderName': 'Krupa Traders',
  'receiverName': 'Ravi Kumar',
  'receiverContact': '9123456780',
  'receiverAddress': 'Plot 12, Station Road',
  'numberOfPackages': 2,
  'chargeableWeight': 14.5,
  'netAmount': 412,
  'bookingBranchId': 'branch-1',
  'deliveryBranchId': 'branch-2',
};

Map<String, dynamic> _sheet(int i, String status) => {
  'id': 'm$i',
  'manifestNumber': 'MFT-26-00$i',
  'status': status,
  'bookingBranchId': 'branch-1',
  'deliveryBranchId': 'branch-2',
  'shipmentCount': 4,
  'totalPackages': 9,
  'totalWeight': 38.5,
  'createdAt': '2026-12-22T09:00:00Z',
  'dispatchedAt': status == 'CREATED' ? null : '2026-12-22T11:00:00Z',
  'driverName': 'Ramesh Patil',
  'driverMobile': '9876543210',
  'remarks': 'Handle with care',
};

Map<String, dynamic> _page(List<Map<String, dynamic>> rows) => {
  'content': rows,
  'page': 0,
  'size': 20,
  'totalElements': rows.length,
  'totalPages': 1,
  'last': true,
  'hasNext': false,
};

Map<String, dynamic> _txn(int i, String type) => {
  'id': 't$i',
  'transactionNo': 'WTX-000$i',
  'transactionType': type,
  'subTransactionType': type == 'CR' ? 'WRC' : 'SBK',
  'amount': 500,
  'balanceBefore': 12000,
  'balanceAfter': 12500,
  'referenceType': 'SHIPMENT',
  'referenceId': 'PUN-26-101',
  'createdByName': 'Test Clerk',
  'createdAt': '2026-12-22T09:00:00Z',
};

FakeHandler _server({required bool vendor}) => (r) async {
  final data = switch (r.path) {
    '/api/v1/branches/directory' => _page([
      {
        'id': 'branch-1',
        'branchCode': 'PUN',
        'branchName': 'Pune Shivajinagar',
        'branchType': vendor ? 'PICKUP_DELIVERY_PARTNER' : 'BRANCH',
      },
      {'id': 'branch-2', 'branchCode': 'CHD', 'branchName': 'Chandrapur Main', 'branchType': 'BRANCH'},
    ]),
    '/api/v1/shipments' => _page([
      _shipment(1, 'BOOKED'),
      _shipment(2, 'DISPATCHED'),
      _shipment(3, 'OUT_FOR_DELIVERY'),
      _shipment(4, 'DELIVERED'),
    ]),
    '/api/v1/shipments/s1' => _shipment(1, 'OUT_FOR_DELIVERY'),
    '/api/v1/shipments/s1/charges' => {'netAmount': 412, 'freightCharge': 350, 'gstAmount': 62},
    '/api/v1/manifests' => _page([_sheet(1, 'CREATED'), _sheet(2, 'DISPATCHED')]),
    '/api/v1/manifests/m1' => _sheet(1, 'CREATED'),
    '/api/v1/manifests/m2' => _sheet(2, 'DISPATCHED'),
    '/api/v1/manifests/m1/shipments' => [_shipment(1, 'MANIFEST_CREATED'), _shipment(2, 'MANIFEST_CREATED')],
    '/api/v1/manifests/m2/shipments' => [_shipment(1, 'DISPATCHED'), _shipment(2, 'DISPATCHED')],
    '/api/v1/shipment-movement/drs' => [
      {
        'deliveryUserId': 'u9',
        'deliveryBranchId': 'branch-1',
        'runDate': '2026-12-22',
        'drsNumber': 'DRS-77',
        'shipmentCount': 6,
        'deliveredCount': 3,
        'pendingCount': 2,
        'failedCount': 1,
      },
    ],
    '/api/v1/shipment-movement/drs/detail' => {
      'drsNumber': 'DRS-77',
      'shipments': [
        for (final (i, s) in ['OUT_FOR_DELIVERY', 'DELIVERED', 'NOT_DELIVERED'].indexed)
          {..._shipment(i + 1, s), 'shipmentId': 's${i + 1}'},
      ],
    },
    '/api/v1/branch-wallet' || '/api/v1/branch-wallet/summary' => _wallet,
    '/api/v1/branch-wallet/transactions' => _page([_txn(1, 'CR'), _txn(2, 'DR'), _txn(3, 'DR')]),
    '/api/v1/branch-wallet/recharge-report' => _page([
      for (final (i, s) in ['SUCCESS', 'PENDING', 'FAILED'].indexed)
        {
          'id': 'r$i',
          'transactionNo': 'RCH-000$i',
          'branchName': 'Pune Shivajinagar',
          'amount': 5000,
          'mode': 'ONLINE',
          'status': s,
          'gatewayOrderId': 'order_abc$i',
          'gatewayPaymentId': 'pay_abc$i',
          'createdAt': '2026-12-22T09:00:00Z',
        },
    ]),
    '/api/v1/branch-wallet/topup-requests' => _page([
      for (final (i, s) in ['PENDING', 'APPROVED', 'REJECTED'].indexed)
        {
          'id': 'q$i',
          'branchId': 'branch-1',
          'requestedAmount': 5000,
          'status': s,
          'remarks': 'Paid by bank transfer',
          'proofImageUrl': '/files/$i.jpg',
          'createdAt': '2026-12-22T09:00:00Z',
        },
    ]),
    '/api/v1/pdp-dashboard' => {
      'pickups': {'open': 3, 'pickedUpThisMonth': 9},
      'deliveries': {'atPartner': 4, 'outForDelivery': 2, 'podPending': 1, 'deliveredThisMonth': 21},
      'earnings': {'earnedThisMonth': 2450},
      'statements': {'outstandingPayable': 1800, 'paidThisMonth': 600},
    },
    '/api/v1/pickups' => _page([
      {
        'id': 'p1',
        'pickupNo': 'PU-1',
        'status': 'ASSIGNED',
        'contactName': 'Patil Agro',
        'contactMobile': '+91 98220 11111',
        'addressLine': 'Plot 7, MIDC',
        'city': 'Kolhapur',
        'pincode': '416001',
        'expectedParcels': 2,
      },
    ]),
    '/api/v1/pdp-earnings' => _page([
      for (final (i, s) in ['ACCRUED', 'BILLED', 'UNRATED'].indexed)
        {
          'id': 'e$i',
          'earningType': 'DELIVERY',
          'referenceNo': 'PUN-26-10$i',
          'status': s,
          'earnedOn': '2026-12-22',
          'chargeableWeightKg': 14.5,
          'ratePerKg': 4,
          'totalAmount': 58,
        },
    ]),
    '/api/v1/dashboard/summary' => {
      'branchOverview': {
        'readyForManifest': 4,
        'manifestsAwaitingDispatch': 1,
        'podOverview': {'pendingUpload': 3},
      },
    },
    '/api/v1/manifests/summary' => {'totalManifests': 2},
    '/api/v1/shipments/summary' => {
      'totalCount': 12,
      'statusCounts': {'IN_SCAN': 6, 'OUT_FOR_DELIVERY': 8},
    },
    '/api/v1/master/payment-modes' => _page([
      {'id': 'paid', 'code': 'PAID', 'name': 'Paid'},
      {'id': 'topay', 'code': 'TOPAY', 'name': 'To pay', 'collectAtDelivery': true},
    ]),
    _ => null,
  };
  return (status: 200, body: ok(data));
};

const _pages = [
  '/home',
  '/bookings',
  '/loading-sheets',
  '/delivery',
  '/delivery?tab=runs',
  '/bookings/new',
  '/shipments/s1',
  '/track',
  '/loading-sheets/new',
  '/loading-sheets/m1',
  '/loading-sheets/m2',
  '/thc?manifestId=m1',
  '/drs/new',
  '/drs/run?user=u9&branch=branch-1&date=2026-12-22',
  '/receive/m2',
  '/pod?shipmentId=s1',
  '/quick-scan/in',
  '/quick-scan/out',
  '/scan-count',
  '/wallet',
  '/wallet/recharge',
  '/wallet/transactions',
  '/wallet/topup/new',
  '/wallet/topup-requests',
  '/wallet/recharge-report',
];

void main() {
  // The phone's real font: the test font is about twice as wide, so nothing would fit.
  setUpAll(() async {
    final fonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    final roboto = FontLoader('Roboto');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      roboto.addFont(File('$fonts/Roboto-$weight.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await roboto.load();
  });

  for (final (name, size, scale) in [
    ('normal phone', const Size(400, 900), 1.0),
    ('small phone', const Size(320, 640), 1.3),
  ]) {
    for (final (vendor, pages) in [
      (false, _pages),
      (true, const ['/home', '/pickups', '/vendor/earnings']),
    ]) {
      for (final page in pages) {
        testWidgets('$name${vendor ? ', vendor' : ''}: $page fits', (t) async {
          final c = await pumpSignedInApp(
            t,
            _server(vendor: vendor),
            permissions: _perms,
            roles: const ['BRANCH_MANAGER'],
          );
          t.view.physicalSize = size;
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          const tabs = ['/home', '/bookings', '/loading-sheets', '/delivery', '/pickups'];
          final router = c.read(routerProvider);
          tabs.contains(page.split('?').first) ? router.go(page) : unawaited(router.push(page));
          await t.pumpAndSettle();
          expect(find.byType(ErrorWidget), findsNothing);
          for (final broken in ['Something went wrong.', 'Unexpected response from server.', 'Your role cannot']) {
            expect(find.textContaining(broken), findsNothing);
          }
          // Down to the end of the page, so every part of it is laid out.
          final lists = find.byType(Scrollable).hitTestable();
          if (lists.evaluate().isNotEmpty) {
            await t.drag(lists.first, const Offset(0, -2500), warnIfMissed: false);
            await t.pumpAndSettle();
          }
          expect(t.takeException(), isNull);
        });
      }
    }
  }
}
