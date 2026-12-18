import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../auth/auth.dart' as auth;
import '../config.dart';
import '../sessions/local_store.dart';

/// An error response from the API, with the message to show the user.
class ApiException implements Exception {
  ApiException(this.statusCode, this.message, {this.where, this.code});

  /// 0 when the server couldn't be reached at all.
  final int statusCode;
  final String message;

  /// For invalid input, where the first problem is, as FastAPI gives it:
  /// e.g. ["body", 3, "calories_kcal"].
  final List<dynamic>? where;

  /// Which kind of refusal, when the API says: e.g. 'stale_version'.
  final String? code;

  /// No signal, or trouble at the server's end: worth trying again later,
  /// with the phone's copy shown meanwhile.
  bool get isTemporary =>
      statusCode == 0 ||
      statusCode == 408 ||
      statusCode == 429 ||
      statusCode >= 500;

  @override
  String toString() => message;
}

/// Thin JSON wrapper around the Dead Bug API.
class ApiClient {
  ApiClient({
    http.Client? httpClient,
    String? baseUrl,
    String? apiKey,
    this.idToken,
    this.timeout = const Duration(seconds: 15),
  }) : _http = httpClient ?? http.Client(),
       _baseUrl = baseUrl ?? Config.apiBaseUrl,
       _apiKey = apiKey ?? Config.devApiKey;

  final http.Client _http;
  final String _baseUrl;
  final String _apiKey;

  /// The signed-in user's ID token, sent instead of the dev key when given.
  final Future<String?> Function()? idToken;

  /// A weak signal shouldn't leave a request hanging.
  final Duration timeout;

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<dynamic> post(String path, [Object? body]) =>
      _send('POST', path, body: body);

  Future<dynamic> put(String path, Object? body) =>
      _send('PUT', path, body: body);

  Future<dynamic> patch(String path, Object? body) =>
      _send('PATCH', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final request = http.Request(
      method,
      Uri.parse('$_baseUrl$path').replace(queryParameters: query),
    );
    final String? token;
    try {
      token = await idToken?.call();
    } on Exception {
      // Renewing an expired token needs signal too: treat it like any other failure to
      // reach the server, so uploads wait and retry.
      throw ApiException(0, "Can't reach the server to check your sign-in.");
    }
    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    } else if (_apiKey.isNotEmpty) {
      request.headers['X-API-Key'] = _apiKey;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(await _http.send(request))
          .timeout(timeout);
    } on http.ClientException {
      throw ApiException(0, "Can't reach the server. Is the API running?");
    } on TimeoutException {
      throw ApiException(0, 'The server took too long to answer.');
    }

    final dynamic decoded;
    try {
      decoded = response.bodyBytes.isEmpty
          ? null
          : jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      // Not from the API: e.g. the host's own error page, or a Wi-Fi sign-in
      // page, which comes with a 200.
      throw response.statusCode >= 400
          ? ApiException(response.statusCode, 'The server had a problem.')
          : ApiException(0, "Can't reach the server.");
    }
    if (response.statusCode >= 400) {
      throw ApiException(
        response.statusCode,
        _message(decoded),
        where: _where(decoded),
        code: _code(decoded),
      );
    }
    return decoded;
  }

  /// FastAPI errors look like {"detail": "..."} or {"detail": {"message": "..."}}
  /// or, for invalid input, {"detail": [{"msg": "..."}, ...]}.
  static String _message(dynamic body) {
    final detail = body is Map ? body['detail'] : null;
    if (detail is String) return detail;
    if (detail is Map && detail['message'] is String) {
      return detail['message'] as String;
    }
    if (detail is List && detail.isNotEmpty && detail.first is Map) {
      return detail.first['msg'].toString();
    }
    return 'Something went wrong';
  }

  static String? _code(dynamic body) {
    final detail = body is Map ? body['detail'] : null;
    return detail is Map && detail['code'] is String
        ? detail['code'] as String
        : null;
  }

  static List<dynamic>? _where(dynamic body) {
    final detail = body is Map ? body['detail'] : null;
    if (detail is List && detail.isNotEmpty && detail.first is Map) {
      if (detail.first['loc'] case final List<dynamic> loc) return loc;
    }
    return null;
  }
}

/// Whose app this is: AccountScope gives each account's app its own.
final accountProvider = Provider<String?>((ref) => auth.signedInAccount);

/// Requests go with the sign-in of [accountProvider]'s account only, and only
/// while this device's data is still its: another tab may have switched it.
final apiClientProvider = Provider<ApiClient>((ref) {
  final account = ref.watch(accountProvider);
  final store = LocalStore(null, account);
  return ApiClient(
    idToken: Config.usesFirebase
        ? () async => await store.isOwn() ? auth.idTokenFor(account) : null
        : null,
  );
});
