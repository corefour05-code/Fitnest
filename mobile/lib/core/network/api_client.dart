import 'package:dio/dio.dart';

import '../config/env.dart';
import '../storage/read_cache.dart';
import '../storage/token_storage.dart';
import 'api_exception.dart';

typedef Json = Map<String, dynamic>;

/// HTTP client with bearer auth and single-flight refresh-token rotation.
/// The client never sends a role or gym id: the server derives both from the session.
class ApiClient {
  ApiClient(
      {required this.tokens,
      required this.cache,
      Dio? dio,
      Dio? plainDio,
      this.onSessionExpired})
      : _dio = dio ?? Dio(_options()),
        _plain = plainDio ?? Dio(_options()) {
    _dio.interceptors.add(QueuedInterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.extra['auth'] != false) {
          final t = await tokens.accessToken;
          if (t != null) options.headers['Authorization'] = 'Bearer $t';
        }
        handler.next(options);
      },
      onError: (err, handler) async {
        final path = err.requestOptions.path;
        final isAuthCall = path.startsWith('/auth/login') ||
            path.startsWith('/auth/refresh') ||
            path.startsWith('/auth/password');
        if (err.response?.statusCode != 401 ||
            isAuthCall ||
            err.requestOptions.extra['retried'] == true) {
          return handler.next(err);
        }
        // Errors are queued, so concurrent 401s arrive one by one. If an earlier one already rotated the
        // tokens, just retry with the new access token instead of refreshing again.
        final sent = '${err.requestOptions.headers['Authorization'] ?? ''}';
        final current = await tokens.accessToken;
        final alreadyRefreshed = current != null && sent != 'Bearer $current';
        if (alreadyRefreshed || await _refresh()) {
          final opts = err.requestOptions..extra['retried'] = true;
          // A multipart body is consumed once sent; resend a fresh copy.
          if (opts.data is FormData)
            opts.data = (opts.data as FormData).clone();
          opts.headers['Authorization'] = 'Bearer ${await tokens.accessToken}';
          try {
            // Retry on the interceptor-free client: a request issued on _dio from inside this queued
            // handler would wait behind it forever if it failed.
            return handler.resolve(await _plain.fetch<dynamic>(opts));
          } on DioException catch (e) {
            return handler.next(e);
          }
        }
        onSessionExpired?.call();
        handler.next(err);
      },
    ));
  }

  /// Generous timeouts: a free Render instance can take up to a minute to wake up.
  static BaseOptions _options() => BaseOptions(
        baseUrl: Env.apiBase,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 60),
        headers: {'Accept': 'application/json'},
      );

  final Dio _dio;

  /// Client without interceptors, used for token refresh and retries.
  final Dio _plain;
  final TokenStorage tokens;
  final ReadCache cache;
  void Function()? onSessionExpired;

  /// Called with the fresh /auth payload whenever tokens rotate.
  void Function(Json tokenResponse)? onTokens;

  Future<bool> _refresh() async {
    final rt = await tokens.refreshToken;
    if (rt == null) return false;
    try {
      final res =
          await _plain.post<Json>('/auth/refresh', data: {'refresh_token': rt});
      final data = res.data!;
      await tokens.save(
          access: data['access_token'] as String,
          refresh: data['refresh_token'] as String);
      onTokens?.call(data);
      return true;
    } on DioException catch (e) {
      // Only discard the session when the server rejected it; keep it through network blips.
      if (e.response != null) await tokens.clear();
      return false;
    }
  }

  Future<T> _wrap<T>(Future<Response<dynamic>> Function() call) async {
    try {
      final res = await call();
      return res.data as T;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<T> get<T>(String path, {Map<String, dynamic>? query}) =>
      _wrap<T>(() => _dio.get<dynamic>(path, queryParameters: _clean(query)));

  /// GET with offline fallback: returns the last cached copy when the network is unavailable.
  Future<T> getCached<T>(String path,
      {Map<String, dynamic>? query, required String scope}) async {
    final key = '$scope|$path|${_clean(query)}';
    try {
      final data = await get<T>(path, query: query);
      await cache.put(key, data);
      return data;
    } on ApiException catch (e) {
      final hit = cache.get(key);
      if (e.isNetwork && hit != null) return hit.data as T;
      rethrow;
    }
  }

  Future<T> post<T>(String path, {Object? body, bool auth = true}) =>
      _wrap<T>(() => _dio.post<dynamic>(path,
          data: body, options: Options(extra: {'auth': auth})));

  /// Multipart upload (e.g. a voice recording). [receiveTimeout] allows slow AI responses.
  Future<T> postForm<T>(String path, FormData form,
          {Duration? receiveTimeout}) =>
      _wrap<T>(() => _dio.post<dynamic>(path,
          data: form, options: Options(receiveTimeout: receiveTimeout)));

  Future<T> postSlow<T>(String path,
          {Object? body,
          Duration receiveTimeout = const Duration(seconds: 90)}) =>
      _wrap<T>(() => _dio.post<dynamic>(path,
          data: body, options: Options(receiveTimeout: receiveTimeout)));

  Future<T> patch<T>(String path, {Object? body}) =>
      _wrap<T>(() => _dio.patch<dynamic>(path, data: body));

  Future<T> put<T>(String path, {Object? body}) =>
      _wrap<T>(() => _dio.put<dynamic>(path, data: body));

  Future<void> delete(String path) =>
      _wrap<dynamic>(() => _dio.delete<dynamic>(path));

  Future<String> getText(String path, {Map<String, dynamic>? query}) =>
      _wrap<String>(() => _dio.get<String>(
            path,
            queryParameters: _clean(query),
            options: Options(responseType: ResponseType.plain),
          ));

  static Map<String, dynamic>? _clean(Map<String, dynamic>? q) => q == null
      ? null
      : (Map.of(q)..removeWhere((_, v) => v == null || v == ''));
}
