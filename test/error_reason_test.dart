import 'dart:io';

import 'package:branch_ops/core/network/api_client.dart';
import 'package:branch_ops/core/network/api_exception.dart';
import 'package:branch_ops/features/printer/thermal_printer.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Future<ApiException> failure(FakeResponse r) async {
  final api = ApiClient(Dio(BaseOptions(baseUrl: 'https://api.test'))..httpClientAdapter = FakeAdapter((_) async => r));
  try {
    await api.get('/x', parse: (d) => d);
  } on ApiException catch (e) {
    return e;
  }
  fail('no error');
}

void main() {
  test('the server reason is kept', () async {
    expect(
      (await failure((status: 422, body: errorBody('Shipment 1 is on a manifest')))).message,
      'Shipment 1 is on a manifest',
    );
  });

  test('a restarting server and a large file are named', () async {
    expect((await failure((status: 503, body: <String, dynamic>{}))).message, contains('restarting'));
    expect((await failure((status: 413, body: <String, dynamic>{}))).message, contains('too large'));
  });

  test('a save whose answer was lost is checked, not repeated', () async {
    final api = ApiClient(
      Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = FakeAdapter((_) async => (status: 504, body: <String, dynamic>{})),
    );
    await expectLater(
      api.post('/x', parse: (d) => d),
      throwsA(isA<ApiException>().having((e) => e.outcomeUnknown, 'outcomeUnknown', isTrue)),
    );
    expect((await failure((status: 504, body: <String, dynamic>{}))).outcomeUnknown, isFalse);
  });

  test('a server fault carries the log reference', () async {
    final e = await failure((status: 500, body: {'success': false, 'message': 'Boom.', 'requestId': '808d3baa-6aa4'}));
    expect(e.message, 'Boom. (Reference 808d3baa)');
  });

  test('an older server naming no field gets its field list added', () async {
    final e = await failure((
      status: 400,
      body: {
        'success': false,
        'message': 'Request validation failed',
        'errors': [
          {'field': 'bookingBranchId', 'message': 'must not be null'},
          {'field': 'declaredValue', 'message': 'Declared Value is required'},
        ],
      },
    ));
    expect(e.message, 'Booking branch must not be null; Declared Value is required');
  });

  test('phone-side faults say what to do', () {
    expect(reasonOf(PlatformException(code: 'camera_access_denied')), contains('phone Settings'));
    expect(reasonOf(const PrinterException('Printer is off.')), 'Printer is off.');
    expect(reasonOf(const SocketException('x')), contains('internet'));
    expect(reasonOf(StateError('x')), contains('StateError'));
  });
}
