import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import '../format.dart';
import 'api_response.dart';

enum ApiErrorKind { network, timeout, unauthorized, forbidden, validation, notFound, server, unknown }

/// One error type for every failed call, with a message safe to show staff.
class ApiException implements Exception {
  const ApiException(
    this.kind,
    this.message, {
    this.statusCode,
    this.errorCode,
    this.fieldErrors = const [],
    this.requestId,
  });

  final ApiErrorKind kind;
  final String message;
  final int? statusCode;
  final String? errorCode;
  final List<FieldError> fieldErrors;
  final String? requestId;

  /// True when the request may or may not have reached the server, so a
  /// non-idempotent call (booking, THC, DRS, deliver) must not be retried blindly.
  bool get outcomeUnknown => kind == ApiErrorKind.timeout;

  factory ApiException.fromDio(DioException e) {
    final status = e.response?.statusCode;
    final body = e.response?.data;
    ApiResponse<Object?>? parsed;
    if (body is Map<String, dynamic>) {
      parsed = ApiResponse.fromJson(body, (d) => d);
    }
    var serverMessage = shipmentWords(parsed?.message);
    final fields = parsed?.errors ?? const <FieldError>[];
    // An older server names the wrong fields only in `errors`.
    if (serverMessage == 'Request validation failed' && fields.isNotEmpty) {
      serverMessage = fields.map(_fieldReason).join('; ');
    }

    // The request may have reached the server before the answer was lost, so a save must be
    // checked, not repeated.
    final saving = e.requestOptions.method.toUpperCase() != 'GET';
    const lost = 'No answer from the server. It may already be saved: check before trying again.';

    ApiErrorKind kind;
    String fallback;
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        kind = ApiErrorKind.timeout;
        fallback = 'The server took too long to respond.';
      case DioExceptionType.connectionError:
        kind = ApiErrorKind.network;
        fallback = 'No connection. Check your internet and try again.';
      case DioExceptionType.badCertificate:
        kind = ApiErrorKind.network;
        fallback = 'This connection is not secure. Check the phone date and time, or try another network.';
      default:
        switch (status) {
          case null when e.error is SocketException || e.error is HttpException:
            kind = saving ? ApiErrorKind.timeout : ApiErrorKind.network;
            fallback = saving ? lost : 'The connection was lost. Check your internet and try again.';
          case 502 || 504 when saving:
            kind = ApiErrorKind.timeout;
            fallback = lost;
          case 400 || 409 || 422:
            kind = ApiErrorKind.validation;
            fallback = 'Please check the details and try again.';
          case 401:
            kind = ApiErrorKind.unauthorized;
            fallback = 'Your session has expired. Please sign in again.';
          case 403:
            kind = ApiErrorKind.forbidden;
            fallback = 'You do not have permission for this action. Ask your company admin for access.';
          case 404:
            kind = ApiErrorKind.notFound;
            fallback = 'This record was not found. It may have been deleted.';
          case 413:
            kind = ApiErrorKind.validation;
            fallback = 'The file is too large. Use a smaller photo.';
          case 429:
            // Not `validation`: a refused token refresh of that kind signs the user out.
            kind = ApiErrorKind.unknown;
            fallback = 'Too many tries. Wait a minute and try again.';
          case 502 || 503 || 504:
            kind = ApiErrorKind.server;
            fallback = 'The server is restarting. Try again in a few minutes.';
          case final s? when s >= 500:
            kind = ApiErrorKind.server;
            fallback = 'Server error. Please try again shortly.';
          default:
            kind = ApiErrorKind.unknown;
            fallback = 'The server gave an answer this app does not understand (${status ?? 'no answer'}).';
        }
    }

    // The reference finds the exact line in the server log.
    final id = parsed?.requestId;
    final ref = (status ?? 0) >= 500 && id != null && id.isNotEmpty
        ? ' (Reference ${id.length > 8 ? id.substring(0, 8) : id})'
        : '';
    return ApiException(
      kind,
      '${(serverMessage != null && serverMessage.isNotEmpty) ? serverMessage : fallback}$ref',
      statusCode: status,
      errorCode: parsed?.errorCode,
      fieldErrors: parsed?.errors ?? const [],
      requestId: parsed?.requestId,
    );
  }

  @override
  String toString() => 'ApiException($kind, $statusCode, $errorCode, requestId=$requestId)';
}

/// A rule written as a whole sentence ("Declared Value is required") already names the field.
String _fieldReason(FieldError f) {
  final text = f.message ?? '';
  if (text.isEmpty) return '${fieldLabel(f.field)} is not valid';
  return RegExp('^[A-Z]').hasMatch(text) ? text : '${fieldLabel(f.field)} $text';
}

/// `bookingBranchId` gives "Booking branch".
String fieldLabel(String? name) {
  final last = (name ?? '').split('.').last.replaceAll(RegExp(r'\[\d*\]'), '');
  final words = last
      .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll(RegExp(r' ids?$', caseSensitive: false), '')
      .toLowerCase()
      .trim();
  return words.isEmpty ? 'A field' : words[0].toUpperCase() + words.substring(1);
}

/// An error that already carries a sentence for staff (e.g. a printer fault).
abstract interface class ReasonedException implements Exception {
  String get message;
}

/// Why something failed, in words for staff. Never just "Something went wrong".
String reasonOf(Object error) => switch (error) {
  ApiException(:final message) when message.isNotEmpty => message,
  ReasonedException(:final message) when message.isNotEmpty => message,
  PlatformException(:final code)
      when code.contains('denied') || code.contains('permission') || code.contains('restricted') =>
    'The phone has not allowed this. Allow Camera and Photos for this app in phone Settings, then try again.',
  PlatformException(:final message, :final code) => 'The phone could not do this: ${message ?? code}.',
  MissingPluginException() => 'This phone does not support this action.',
  SocketException() => 'The connection was lost. Check your internet and try again.',
  FileSystemException() => 'The file could not be read or saved on this phone. Check free space and try again.',
  _ => 'The app had a problem (${error.runtimeType}). Try again; if it repeats, tell support.',
};
