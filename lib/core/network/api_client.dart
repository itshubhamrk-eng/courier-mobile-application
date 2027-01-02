import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/env.dart';
import '../format.dart';
import 'api_exception.dart';
import 'api_response.dart';
import 'auth_interceptor.dart';

Dio _newDio() {
  final dio = Dio(
    BaseOptions(
      baseUrl: Env.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 60),
      headers: {'Accept': 'application/json'},
    ),
  );
  if (Env.isDev && kDebugMode) {
    dio.interceptors.add(_SafeLogInterceptor());
  }
  return dio;
}

/// No auth header. Used only for `/auth/login`, `/auth/refresh` and `/auth/logout`.
final bareDioProvider = Provider<Dio>((ref) => _newDio());

/// Every other call: adds the bearer token and refreshes it when needed.
final dioProvider = Provider<Dio>((ref) {
  final dio = _newDio();
  dio.interceptors.insert(0, AuthInterceptor(dio, () => ref.read(tokenSourceProvider)));
  return dio;
});

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(dioProvider)));

/// Thin wrapper that unwraps `ApiResponse.data` and turns every failure into [ApiException].
class ApiClient {
  ApiClient(this._dio);

  final Dio _dio;

  Future<T> get<T>(String path, {Map<String, dynamic>? query, required T Function(Object? data) parse}) =>
      _send(() => _dio.get<Object?>(path, queryParameters: query), parse);

  /// Every row of a paged list. The server returns at most [pageSize] rows a
  /// request and silently cuts a bigger `size`, so this walks the pages.
  Future<List<T>> getAll<T>(
    String path, {
    Map<String, dynamic>? query,
    required T Function(Map<String, dynamic> item) parseItem,
    int pageSize = 100,
    int maxPages = 50,
  }) async {
    final all = <T>[];
    for (var page = 0; page < maxPages; page++) {
      final p = await get(
        path,
        query: {...?query, 'page': page, 'size': pageSize},
        parse: (d) => PageResponse.fromJson(jMap(d), parseItem),
      );
      all.addAll(p.content);
      if (!p.hasNext || p.content.isEmpty) break;
    }
    return all;
  }

  Future<T> post<T>(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    required T Function(Object? data) parse,
    Options? options,
    ProgressCallback? onSendProgress,
  }) => _send(
    () =>
        _dio.post<Object?>(path, data: body, queryParameters: query, options: options, onSendProgress: onSendProgress),
    parse,
  );

  Future<T> put<T>(String path, {Object? body, required T Function(Object? data) parse}) =>
      _send(() => _dio.put<Object?>(path, data: body), parse);

  Future<T> patch<T>(String path, {Object? body, required T Function(Object? data) parse}) =>
      _send(() => _dio.patch<Object?>(path, data: body), parse);

  Future<T> delete<T>(String path, {required T Function(Object? data) parse}) =>
      _send(() => _dio.delete<Object?>(path), parse);

  Future<T> _send<T>(Future<Response<Object?>> Function() call, T Function(Object? data) parse) async {
    try {
      final res = await call();
      final body = res.data;
      if (body is! Map<String, dynamic>) {
        throw const ApiException(ApiErrorKind.unknown, 'Unexpected response from server.');
      }
      // Envelope first (no parsing), so a failure never runs the success parser.
      final api = ApiResponse.fromJson(body, (d) => d);
      if (!api.success) {
        throw ApiException(
          ApiErrorKind.validation,
          api.message ?? 'Request failed.',
          statusCode: res.statusCode,
          errorCode: api.errorCode,
          fieldErrors: api.errors,
          requestId: api.requestId,
        );
      }
      // `data` may be null (e.g. "no DRS yet"); the parser decides what that means.
      return parse(api.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    } on TypeError {
      // Response did not have the shape this app expects (backend changed?).
      throw const ApiException(ApiErrorKind.unknown, 'Unexpected response from server.');
    }
  }
}

/// Logs method, path and status only: never headers or bodies, so tokens,
/// passwords and OTPs stay out of logs.
class _SafeLogInterceptor extends Interceptor {
  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    debugPrint('[api] ${response.requestOptions.method} ${response.requestOptions.path} -> ${response.statusCode}');
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    debugPrint(
      '[api] ${err.requestOptions.method} ${err.requestOptions.path} -> ${err.response?.statusCode ?? err.type.name}',
    );
    handler.next(err);
  }
}
