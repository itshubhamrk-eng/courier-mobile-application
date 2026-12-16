import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/features/drs/data/drs_repository.dart';
import 'package:branch_ops/features/loading_sheet/data/loading_sheet_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// The server returns at most 100 rows a request, whatever size is asked for.
FakeHandler cappedServer(int total, List<Map<String, dynamic>> seen) => (r) async {
  seen.add(r.queryParameters);
  final size = (int.parse('${r.queryParameters['size']}')).clamp(1, 100);
  final page = int.parse('${r.queryParameters['page'] ?? 0}');
  final from = page * size;
  final rows = [
    for (var i = from; i < total && i < from + size; i++)
      {'id': 's$i', 'shipmentNumber': 'S-$i', 'trackingNumber': 'T$i', 'status': 'BOOKED'},
  ];
  return (
    status: 200,
    body: ok({
      'content': rows,
      'page': page,
      'size': size,
      'totalElements': total,
      'totalPages': (total / size).ceil(),
      'hasNext': from + size < total,
    }),
  );
};

ApiClient client(FakeHandler h) =>
    ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = FakeAdapter(h));

void main() {
  test('manifest stock loads every page, not just the first 100', () async {
    final seen = <Map<String, dynamic>>[];
    final stock = await LoadingSheetRepository(client(cappedServer(176, seen))).stock(branchId: 'b1');
    expect(stock, hasLength(176));
    expect(stock.last.shipmentNumber, 'S-175', reason: 'the newest booking must be there');
    expect(seen.map((q) => q['page']), [0, 1]);
  });

  test('ready for delivery loads every page', () async {
    final seen = <Map<String, dynamic>>[];
    final rows = await DrsRepository(client(cappedServer(130, seen))).readyForDelivery('b1', DrsSource.branch);
    expect(rows, hasLength(130));
  });
}
