import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fitnest/core/network/api_client.dart';
import 'package:fitnest/core/network/api_exception.dart';
import 'package:fitnest/core/storage/read_cache.dart';
import 'package:fitnest/core/storage/token_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeTokens extends TokenStorage {
  FakeTokens({this.access, this.refresh});

  String? access;
  String? refresh;

  @override
  Future<String?> get accessToken async => access;

  @override
  Future<String?> get refreshToken async => refresh;

  @override
  Future<void> save({required String access, required String refresh}) async {
    this.access = access;
    this.refresh = refresh;
  }

  @override
  Future<void> clear() async {
    access = null;
    refresh = null;
  }
}

/// Answers every request through [handler] without any network.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions o) handler;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.path} ${o.headers['Authorization'] ?? ''}');
    return handler(o);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });

ApiClient client(FakeTokens tokens, FakeAdapter adapter, ReadCache cache) {
  Dio make() => Dio(BaseOptions(baseUrl: 'https://api.test/api/v1'))..httpClientAdapter = adapter;
  return ApiClient(tokens: tokens, cache: cache, dio: make(), plainDio: make());
}

void main() {
  late ReadCache cache;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = ReadCache(await SharedPreferences.getInstance());
  });

  test('a rejected refresh token signs out instead of hanging (stale login after app update)', () async {
    final tokens = FakeTokens(access: 'old-access', refresh: 'old-refresh');
    final adapter = FakeAdapter((o) => json(401, {
          'error': {'code': 'unauthorized', 'message': 'Session expired'},
        }));
    var expired = false;
    final api = client(tokens, adapter, cache)..onSessionExpired = () => expired = true;

    await expectLater(
      api.get<Map<String, dynamic>>('/auth/me').timeout(const Duration(seconds: 5)),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)),
    );
    expect(expired, isTrue);
    expect(tokens.refresh, isNull, reason: 'server-rejected session is discarded');
  });

  test('an expired access token is refreshed once and the request retried', () async {
    final tokens = FakeTokens(access: 'old-access', refresh: 'good-refresh');
    final adapter = FakeAdapter((o) {
      if (o.path == '/auth/refresh') {
        return json(200, {'access_token': 'new-access', 'refresh_token': 'new-refresh', 'me': null});
      }
      return o.headers['Authorization'] == 'Bearer new-access'
          ? json(200, {'ok': true})
          : json(401, {'error': {'code': 'unauthorized', 'message': 'expired'}});
    });
    final api = client(tokens, adapter, cache);
    api.onTokens = (_) {};

    final r = await api.get<Map<String, dynamic>>('/members').timeout(const Duration(seconds: 5));
    expect(r['ok'], isTrue);
    expect(tokens.access, 'new-access');
    expect(adapter.calls.where((c) => c.contains('/auth/refresh')).length, 1);
  });

  test('a network failure during refresh keeps the saved session', () async {
    final tokens = FakeTokens(access: 'old-access', refresh: 'good-refresh');
    final adapter = FakeAdapter((o) {
      if (o.path == '/auth/refresh') {
        throw DioException.connectionError(requestOptions: o, reason: 'offline');
      }
      return json(401, {'error': {'code': 'unauthorized', 'message': 'expired'}});
    });
    final api = client(tokens, adapter, cache);

    await expectLater(api.get<dynamic>('/members').timeout(const Duration(seconds: 5)), throwsA(isA<ApiException>()));
    expect(tokens.refresh, 'good-refresh');
  });
}
