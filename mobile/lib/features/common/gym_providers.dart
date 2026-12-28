import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../authentication/session.dart';

/// Shared, tenant-scoped data. Every request is authorised server-side against the
/// session's workspace — these providers never pass a gym id.

final plansProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final list = await ref.watch(apiProvider).getCached<List<dynamic>>(
      '/membership-plans',
      query: {'include_inactive': true},
      scope: ref.watch(cacheScopeProvider));
  return list.cast<Json>();
});

final activePlansProvider = Provider.autoDispose<AsyncValue<List<Json>>>(
  (ref) => ref
      .watch(plansProvider)
      .whenData((l) => l.where((p) => p['is_active'] == true).toList()),
);

final teamProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final list = await ref.watch(apiProvider).get<List<dynamic>>('/gym/team');
  return list.cast<Json>();
});

/// Unread notifications. Re-checked every 45 s while visible and whenever the app returns to the
/// foreground (see app.dart), so new announcements show up without restarting the app.
final unreadCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final timer = Timer(const Duration(seconds: 45), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  final r =
      await ref.watch(apiProvider).get<Json>('/notifications/unread-count');
  return r['count'] as int;
});

/// Members assigned to the signed-in trainer (staff or owner). PT clients first.
final myClientsProvider =
    FutureProvider.autoDispose.family<List<Json>, String>((ref, q) async {
  final list = await ref
      .watch(apiProvider)
      .get<List<dynamic>>('/trainer/clients', query: {'q': q});
  return list.cast<Json>();
});

/// Simple member search used by pickers (attendance, payments, workouts, enquiries).
final memberSearchProvider =
    FutureProvider.autoDispose.family<List<Json>, String>((ref, q) async {
  final r = await ref
      .watch(apiProvider)
      .get<Json>('/members', query: {'q': q, 'page_size': 20});
  return (r['items'] as List).cast<Json>();
});
