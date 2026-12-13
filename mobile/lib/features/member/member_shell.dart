import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../common/app_chrome.dart';
import '../workouts/workouts_screen.dart' show weekdays;

/// Member self-service endpoints are pinned server-side to the signed-in member.
final memberHomeProvider = FutureProvider.autoDispose<Json>(
    (ref) => ref.watch(apiProvider).getCached<Json>('/me/member/home', scope: ref.watch(cacheScopeProvider)));

final memberMembershipsProvider = FutureProvider.autoDispose<List<Json>>((ref) async => (await ref
        .watch(apiProvider)
        .getCached<List<dynamic>>('/me/member/memberships', scope: ref.watch(cacheScopeProvider)))
    .cast<Json>());

final memberAttendanceProvider = FutureProvider.autoDispose<List<Json>>((ref) async => (await ref
        .watch(apiProvider)
        .getCached<List<dynamic>>('/me/member/attendance', scope: ref.watch(cacheScopeProvider)))
    .cast<Json>());

final memberPaymentsProvider = FutureProvider.autoDispose<List<Json>>((ref) async => (await ref
        .watch(apiProvider)
        .getCached<List<dynamic>>('/me/member/payments', scope: ref.watch(cacheScopeProvider)))
    .cast<Json>());

final memberWorkoutProvider = FutureProvider.autoDispose<Json?>(
    (ref) => ref.watch(apiProvider).getCached<Json?>('/me/member/workout', scope: ref.watch(cacheScopeProvider)));

class MemberShell extends ConsumerStatefulWidget {
  const MemberShell({super.key});

  @override
  ConsumerState<MemberShell> createState() => _MemberShellState();
}

class _MemberShellState extends ConsumerState<MemberShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: const WorkspaceAppBar(),
        body: IndexedStack(index: _tab, children: [
          MemberHome(onOpenTab: (i) => setState(() => _tab = i)),
          const MemberMembershipTab(),
          const MemberAttendanceTab(),
          const MemberWorkoutTab(),
          const MemberPaymentsTab(),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.card_membership_outlined), selectedIcon: Icon(Icons.card_membership), label: 'Plan'),
            NavigationDestination(icon: Icon(Icons.event_available_outlined), selectedIcon: Icon(Icons.event_available), label: 'Visits'),
            NavigationDestination(icon: Icon(Icons.fitness_center_outlined), selectedIcon: Icon(Icons.fitness_center), label: 'Workout'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Payments'),
          ],
        ),
      );
}

class MemberHome extends ConsumerWidget {
  const MemberHome({super.key, required this.onOpenTab});

  final ValueChanged<int> onOpenTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(memberHomeProvider);
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(memberHomeProvider.future),
      child: AsyncView<Json>(
        value: home,
        onRetry: () => ref.invalidate(memberHomeProvider),
        builder: (d) {
          final m = d['member'] as Json;
          final gym = d['gym'] as Json;
          final cur = gym['currency'] as String? ?? 'INR';
          final ms = d['membership'] as Json?;
          final att = d['attendance'] as Json;
          final anns = (d['announcements'] as List).cast<Json>();
          final pending = toNum(d['pending_balance']);
          return ListView(padding: const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl), children: [
            // Membership hero card
            Container(
              padding: const EdgeInsets.all(FnSpace.xl),
              decoration: BoxDecoration(color: FnColors.ink, borderRadius: BorderRadius.circular(FnRadius.lg)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text((m['name'] as String).toUpperCase(),
                        style: t.labelSmall?.copyWith(color: FnColors.white.withValues(alpha: 0.7))),
                  ),
                  Text(m['member_code'] as String, style: t.labelSmall?.copyWith(color: FnColors.lime)),
                ]),
                const SizedBox(height: FnSpace.lg),
                if (ms == null) ...[
                  Text('No active membership', style: t.headlineSmall?.copyWith(color: FnColors.white)),
                  const SizedBox(height: FnSpace.xs),
                  Text('Visit the front desk to start or renew a plan.',
                      style: t.bodySmall?.copyWith(color: FnColors.white.withValues(alpha: 0.7))),
                ] else ...[
                  Text(ms['plan_name'] as String, style: t.headlineSmall?.copyWith(color: FnColors.white)),
                  const SizedBox(height: FnSpace.md),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(ms['status'] == 'active' ? '${ms['days_remaining']}' : '—',
                        style: t.headlineMedium?.copyWith(color: FnColors.lime, fontSize: 40)),
                    const SizedBox(width: FnSpace.sm),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(ms['status'] == 'active' ? 'days left' : titleCase(ms['status'] as String),
                          style: t.bodyMedium?.copyWith(color: FnColors.white)),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text('Ends ${dateLabel(ms['end_date'])}',
                          style: t.bodySmall?.copyWith(color: FnColors.white.withValues(alpha: 0.7))),
                    ),
                  ]),
                ],
              ]),
            ),
            if (pending > 0) ...[
              const SizedBox(height: FnSpace.md),
              Card(
                color: FnColors.warning.withValues(alpha: 0.07),
                child: ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined, color: FnColors.warning),
                  title: Text('Balance due ${money(pending, currency: cur)}'),
                  subtitle: const Text('Pay at the front desk. Your receipt will appear in Payments.'),
                  onTap: () => onOpenTab(4),
                ),
              ),
            ],
            const SectionHeader('Activity'),
            StatGrid(children: [
              StatCard(label: 'Visits this month', value: '${att['visits_this_month']}', icon: Icons.event_available_outlined,
                  onTap: () => onOpenTab(2)),
              StatCard(label: 'Last visit', value: att['last_visit'] == null ? '—' : DateFormat('d MMM').format(parseDate(att['last_visit'])!),
                  icon: Icons.history),
            ]),
            if (d['workout_plan'] != null) ...[
              const SectionHeader('Workout'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.fitness_center),
                  title: Text(d['workout_plan']['name'] as String),
                  subtitle: Text(d['trainer'] == null ? 'Assigned by your gym' : 'Trainer: ${d['trainer']['name']}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => onOpenTab(3),
                ),
              ),
            ],
            if (anns.isNotEmpty) ...[
              const SectionHeader('From your gym'),
              ListCard(children: [
                for (final a in anns)
                  ListTile(
                    title: Text(a['title'] as String),
                    subtitle: Text('${a['body']}\n${dateLabel(a['created_at'])}'),
                    isThreeLine: true,
                  ),
              ]),
            ],
            const SectionHeader('Your gym'),
            ListCard(children: [
              KeyValueRow('Gym', gym['name'] as String),
              if (gym['phone'] != null) KeyValueRow('Phone', gym['phone'] as String),
              if (gym['address'] != null) KeyValueRow('Address', gym['address'] as String),
            ]),
          ]);
        },
      ),
    );
  }
}

class MemberMembershipTab extends ConsumerWidget {
  const MemberMembershipTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subs = ref.watch(memberMembershipsProvider);
    final cur = ref.watch(workspaceProvider)?.currency ?? 'INR';
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(memberMembershipsProvider.future),
      child: AsyncView<List<Json>>(
        value: subs,
        onRetry: () => ref.invalidate(memberMembershipsProvider),
        isEmpty: (l) => l.isEmpty,
        empty: const EmptyState(icon: Icons.card_membership, title: 'No memberships yet'),
        builder: (list) => ListView.separated(
          padding: const EdgeInsets.all(FnSpace.lg),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
          itemBuilder: (_, i) {
            final s = list[i];
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(FnSpace.lg),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(s['plan_name'] as String, style: t.titleMedium)),
                    StatusBadge(s['effective_status'] as String),
                  ]),
                  const SizedBox(height: FnSpace.xs),
                  Text('${dateLabel(s['start_date'])} – ${dateLabel(s['end_date'])} · ${s['duration_days']} days', style: t.bodySmall),
                  const SizedBox(height: FnSpace.md),
                  const Divider(),
                  KeyValueRow('Price', money(s['price'], currency: cur)),
                  if (toNum(s['discount']) > 0) KeyValueRow('Discount', money(s['discount'], currency: cur)),
                  KeyValueRow('Paid', money(s['amount_paid'], currency: cur)),
                  KeyValueRow('Balance', money(s['balance_due'], currency: cur),
                      valueStyle: toNum(s['balance_due']) > 0 ? t.bodyMedium?.copyWith(color: FnColors.warning, fontWeight: FontWeight.w600) : null),
                  if ((s['extended_days'] as int? ?? 0) > 0) KeyValueRow('Extended', '${s['extended_days']} days'),
                  if ((s['total_frozen_days'] as int? ?? 0) > 0) KeyValueRow('Frozen', '${s['total_frozen_days']} days'),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }
}

class MemberAttendanceTab extends ConsumerWidget {
  const MemberAttendanceTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(memberAttendanceProvider);
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(memberAttendanceProvider.future),
      child: AsyncView<List<Json>>(
        value: rows,
        onRetry: () => ref.invalidate(memberAttendanceProvider),
        isEmpty: (l) => l.isEmpty,
        empty: const EmptyState(icon: Icons.event_available_outlined, title: 'No visits yet',
            body: 'Your check-ins at the gym will appear here.'),
        builder: (list) {
          final now = DateTime.now();
          final thisMonth = list.where((a) {
            final d = parseDate(a['check_in_at'])!;
            return d.year == now.year && d.month == now.month;
          }).length;
          return ListView(padding: const EdgeInsets.all(FnSpace.lg), children: [
            StatGrid(children: [
              StatCard(label: 'This month', value: '$thisMonth'),
              StatCard(label: 'Recent visits', value: '${list.length}', caption: 'Last 120 shown'),
            ]),
            const SizedBox(height: FnSpace.md),
            ListCard(children: [
              for (final a in list)
                ListTile(
                  dense: true,
                  title: Text(DateFormat('EEE, d MMM yyyy').format(parseDate(a['check_in_at'])!)),
                  subtitle: Text('${timeLabel(a['check_in_at'])}'
                      '${a['check_out_at'] == null ? '' : ' – ${timeLabel(a['check_out_at'])}'}', style: t.bodySmall),
                ),
            ]),
          ]);
        },
      ),
    );
  }
}

class MemberWorkoutTab extends ConsumerWidget {
  const MemberWorkoutTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = ref.watch(memberWorkoutProvider);
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(memberWorkoutProvider.future),
      child: AsyncView<Json?>(
        value: w,
        onRetry: () => ref.invalidate(memberWorkoutProvider),
        isEmpty: (d) => d == null,
        empty: const EmptyState(icon: Icons.fitness_center, title: 'No workout plan assigned',
            body: 'Your trainer will assign a plan. It will appear here.'),
        builder: (d) {
          final plan = d!['plan'] as Json;
          final ex = (plan['exercises'] as List).cast<Json>();
          final byDay = <int, List<Json>>{};
          for (final e in ex) {
            byDay.putIfAbsent(e['day_of_week'] as int, () => []).add(e);
          }
          final today = DateTime.now().weekday;
          final days = byDay.keys.toList()..sort();
          return ListView(padding: const EdgeInsets.all(FnSpace.lg), children: [
            Text(plan['name'] as String, style: t.headlineSmall),
            Text(
              [if (plan['level'] != null) titleCase(plan['level'] as String), if (plan['goal'] != null) plan['goal'],
                if (d['trainer'] != null) 'Trainer: ${d['trainer']['name']}'].join(' · '),
              style: t.bodySmall,
            ),
            if (d['trainer_notes'] != null) ...[
              const SizedBox(height: FnSpace.md),
              Card(child: Padding(padding: const EdgeInsets.all(FnSpace.lg), child: Text(d['trainer_notes'] as String))),
            ],
            if (days.isEmpty) const EmptyState(title: 'No exercises in this plan yet'),
            for (final day in days) ...[
              SectionHeader(day == today ? '${weekdays[day - 1]} · Today' : weekdays[day - 1]),
              ListCard(children: [
                for (final e in byDay[day]!)
                  ListTile(
                    title: Text(e['name'] as String),
                    subtitle: Text(
                      [
                        if (e['sets'] != null) '${e['sets']} sets',
                        if (e['reps'] != null) '${e['reps']} reps',
                        if (e['duration_minutes'] != null) '${e['duration_minutes']} min',
                        if (e['rest_seconds'] != null) 'rest ${e['rest_seconds']}s',
                        if (e['instructions'] != null) e['instructions'],
                      ].join(' · '),
                      style: t.bodySmall,
                    ),
                  ),
              ]),
            ],
          ]);
        },
      ),
    );
  }
}

class MemberPaymentsTab extends ConsumerWidget {
  const MemberPaymentsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(memberPaymentsProvider);
    final cur = ref.watch(workspaceProvider)?.currency ?? 'INR';
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(memberPaymentsProvider.future),
      child: AsyncView<List<Json>>(
        value: rows,
        onRetry: () => ref.invalidate(memberPaymentsProvider),
        isEmpty: (l) => l.isEmpty,
        empty: const EmptyState(icon: Icons.receipt_long_outlined, title: 'No payments yet'),
        builder: (list) => ListView.separated(
          padding: const EdgeInsets.all(FnSpace.lg),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
          itemBuilder: (_, i) {
            final p = list[i];
            final reversed = p['status'] == 'reversed';
            return Card(
              child: ListTile(
                title: Text(money(p['amount'], currency: cur),
                    style: t.titleMedium?.copyWith(decoration: reversed ? TextDecoration.lineThrough : null)),
                subtitle: Text('Receipt ${p['receipt_no'] ?? '—'} · ${titleCase(p['method'] as String)} · ${dateLabel(p['paid_at'])}',
                    style: t.bodySmall),
                trailing: toNum(p['refunded_amount']) > 0
                    ? StatusBadge('pending', label: 'Refunded ${money(p['refunded_amount'], currency: cur)}')
                    : StatusBadge(p['status'] as String),
              ),
            );
          },
        ),
      ),
    );
  }
}
