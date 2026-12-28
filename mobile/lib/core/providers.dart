import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'network/api_client.dart';
import 'push/push_service.dart';
import 'storage/read_cache.dart';
import 'storage/token_storage.dart';

/// Overridden in main() once SharedPreferences has loaded.
final sharedPrefsProvider = Provider<SharedPreferences>(
    (_) => throw UnimplementedError('override in main'));

final tokenStorageProvider = Provider<TokenStorage>((_) => TokenStorage());

final readCacheProvider =
    Provider<ReadCache>((ref) => ReadCache(ref.watch(sharedPrefsProvider)));

final apiProvider = Provider<ApiClient>(
  (ref) => ApiClient(
      tokens: ref.watch(tokenStorageProvider),
      cache: ref.watch(readCacheProvider)),
);

final pushServiceProvider =
    Provider<PushService>((ref) => PushService(ref.watch(apiProvider)));
