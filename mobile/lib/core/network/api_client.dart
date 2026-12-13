import 'package:dio/dio.dart';

import '../config/env.dart';
import '../storage/read_cache.dart';
import '../storage/token_storage.dart';
import 'api_exception.dart';

typedef Json = Map<String, dynamic>;

/// HTTP client with bearer auth and single-flight refresh-token rotation.
/// The client never sends a role or gym id: the server derives both from the session.
class ApiClient {
  ApiClient({required this.tokens, required this.cache, Dio? dio, this.onSessionExpired})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: Env.apiBase,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
              headers: {'Accept': 'application/json'},
            )) {
    _dio.interceptors.add(QueuedInterceptorsWrapper(
      onRequest: (options, handler) async {
        if (options.extra['auth'] != false) {
          final t = await tokens.accessToken;
          if (t != null) options.headers['Authorization'] = 'Bearer $t';
        }
        handler.next(options);
      },
      onError: (err, handler) async {
        final isAuthCall = err.requestOptions.path.startsWith('/auth/refresh') ||
            err.requestOptions.path.startsWith('/auth/login');
        if (err.response?.statusCode == 401 && !isAuthCall && err.requestOptions.extra['retried'] != true) {
          if (await _refresh()) {
            final opts = err.requestOptions..extra['retried'] = true;
            opts.headers['Authorization'] = 'Bearer ${await tokens.accessToken}';
            try {
              return handler.resolve(await _dio.fetch(opts));
            } on DioException catch (e) {
              return handler.next(e);
            }
          }
          onSessionExpired?.call();
        }
        handler.next(err);
      },
    ));
  }

  final Dio _dio;
  final TokenStorage tokens;
  final ReadCache cache;
  void Function()? onSessionExpired;

  /// Called with the fresh /auth payload whenever tokens rotate.
  void Function(Json tokenResponse)? onTokens;

  Future<bool> _refresh() async {
    final rt = await tokens.refreshToken;
    if (rt == null) return false;
    try {
      final res = await _dio.post<Json>('/auth/refresh',
          data: {'refresh_token': rt}, options: Options(extra: {'auth': false}));
      final data = res.data!;
      await tokens.save(access: data['access_token'] as String, refresh: data['refresh_token'] as String);
      onTokens?.call(data);
      return true;
    } on DioException {
      await tokens.clear();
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
  Future<T> getCached<T>(String path, {Map<String, dynamic>? query, required String scope}) async {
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
      _wrap<T>(() => _dio.post<dynamic>(path, data: body, options: Options(extra: {'auth': auth})));

  Future<T> patch<T>(String path, {Object? body}) => _wrap<T>(() => _dio.patch<dynamic>(path, data: body));

  Future<T> put<T>(String path, {Object? body}) => _wrap<T>(() => _dio.put<dynamic>(path, data: body));

  Future<void> delete(String path) => _wrap<dynamic>(() => _dio.delete<dynamic>(path));

  Future<String> getText(String path, {Map<String, dynamic>? query}) => _wrap<String>(() => _dio.get<String>(
        path,
        queryParameters: _clean(query),
        options: Options(responseType: ResponseType.plain),
      ));

  static Map<String, dynamic>? _clean(Map<String, dynamic>? q) =>
      q == null ? null : (Map.of(q)..removeWhere((_, v) => v == null || v == ''));
}
