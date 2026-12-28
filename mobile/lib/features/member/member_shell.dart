import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../attendance/qr_attendance_screen.dart';
import '../common/app_chrome.dart';
import '../workouts/workouts_screen.dart' show weekdays;

/// Member self-service endpoints are pinned server-side to the signed-in member.
final memberHomeProvider = FutureProvider.autoDispose<Json>((ref) => ref
    .watch(apiProvider)
    .getCached<Json>('/me/member/home', scope: ref.watch(cacheScopeProvider)));

final memberMembershipsProvider = FutureProvider.autoDispose<List<Json>>(
    (ref) async => (await ref.watch(apiProvider).getCached<List<dynamic>>(
            '/me/member/memberships',
            scope: ref.watch(cacheScopeProvider)))
        .cast<Json>());

final memberAttendanceProvider = FutureProvider.autoDispose<List<Json>>(
    (ref) async => (await ref.watch(apiProvider).getCached<List<dynamic>>(
            '/me/member/attendance',
            scope: ref.watch(cacheScopeProvider)))
        .cast<Json>());

final memberPaymentsProvider = FutureProvider.autoDispose<List<Json>>(
    (ref) async => (await ref.watch(apiProvider).getCached<List<dynamic>>(
            '/me/member/payments',
            scope: ref.watch(cacheScopeProvider)))
        .cast<Json>());

final memberPtSessionsProvider = FutureProvider.autoDispose<List<Json>>(
    (ref) async => (await ref
            .watch(apiProvider)
            .get<List<dynamic>>('/me/member/pt-sessions'))
        .cast<Json>());

final memberWorkoutProvider = FutureProvider.autoDispose<Json?>((ref) => ref
    .watch(apiProvider)
    .getCached<Json?>('/me/member/workout',
        scope: ref.watch(cacheScopeProvider)));

class MemberShell extends ConsumerStatefulWidget {
  const MemberShell({super.key});

  @override
  ConsumerState<MemberShell> createState() => _MemberShellState();
}

class _MemberShellState extends ConsumerState<MemberShell> {
  int _tab = 0;
  final _visited = <int>{0};
  final _lastRefresh = <int, DateTime>{};

  void _refreshTabIfStale(int i, String key) {
    final now = DateTime.now();
    final last = _lastRefresh[i];
    if (last != null && now.difference(last).inSeconds < 8) return;
    _lastRefresh[i] = now;
    switch (key) {
      case 'home':
        ref.invalidate(memberHomeProvider);
      case 'plan':
        ref.invalidate(memberMembershipsProvider);
      case 'visits':
        ref.invalidate(memberAttendanceProvider);
      case 'workout':
        ref.invalidate(memberWorkoutProvider);
        ref.invalidate(memberPtSessionsProvider);
      case 'payments':
        ref.invalidate(memberPaymentsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workouts =
        ref.watch(workspaceProvider)?.hasFeature('workouts') ?? false;
    final tabs = <(String, NavigationDestination, Widget Function())>[
      (
        'home',
        const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home'),
        () => const SizedBox.shrink()
      ),
      (
        'plan',
        const NavigationDestination(
            icon: Icon(Icons.card_membership_outlined),
            selectedIcon: Icon(Icons.card_membership),
            label: 'Plan'),
        () => const MemberMembershipTab()
      ),
      (
        'visits',
        const NavigationDestination(
            icon: Icon(Icons.event_available_outlined),
            selectedIcon: Icon(Icons.event_available),
            label: 'Visits'),
        () => const MemberAttendanceTab()
      ),
      if (workouts)
        (
          'workout',
          const NavigationDestination(
              icon: Icon(Icons.fitness_center_outlined),
              selectedIcon: Icon(Icons.fitness_center),
              label: 'Workout'),
          () => const MemberWorkoutTab()
        ),
      (
        'payments',
        const NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Payments'),
        () => const MemberPaymentsTab()
      ),
    ];
    void open(String key) {
      final i = tabs.indexWhere((x) => x.$1 == key);
      if (i >= 0) {
        setState(() {
          _visited.add(i);
          _tab = i;
        });
      }
    }

    final index = _tab < tabs.length ? _tab : 0;
    return Scaffold(
      appBar: const WorkspaceAppBar(),
      body: IndexedStack(index: index, children: [
        for (var i = 0; i < tabs.length; i++)
          _visited.contains(i)
              ? RepaintBoundary(
                  child: tabs[i].$1 == 'home'
                      ? MemberHome(onOpen: open)
                      : tabs[i].$3(),
                )
              : const SizedBox.shrink(),
      ]),
      bottomNavigationBar: NavigationBar(
        animationDuration: const Duration(milliseconds: 160),
        selectedIndex: index,
        onDestinationSelected: (i) {
          if (index == i) {
            _refreshTabIfStale(i, tabs[i].$1);
            return;
          }
          final alreadyVisited = _visited.contains(i);
          setState(() {
            _visited.add(i);
            _tab = i;
          });
          if (alreadyVisited) _refreshTabIfStale(i, tabs[i].$1);
        },
        destinations: [for (final x in tabs) x.$2],
      ),
    );
  }
}

class MemberHome extends ConsumerWidget {
  const MemberHome({super.key, required this.onOpen});

  /// Opens a tab by key: plan, visits, workout, payments.
  final ValueChanged<String> onOpen;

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
          return ListView(
              padding: const EdgeInsets.fromLTRB(
                  FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl),
              children: [
                // Membership hero card
                Container(
                  padding: const EdgeInsets.all(FnSpace.xl),
                  decoration: BoxDecoration(
                      color: FnColors.ink,
                      borderRadius: BorderRadius.circular(FnRadius.lg)),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                            child: Text((m['name'] as String).toUpperCase(),
                                style: t.labelSmall?.copyWith(
                                    color:
                                        FnColors.white.withValues(alpha: 0.7))),
                          ),
                          Text(m['member_code'] as String,
                              style:
                                  t.labelSmall?.copyWith(color: FnColors.lime)),
                        ]),
                        const SizedBox(height: FnSpace.lg),
                        if (ms == null) ...[
                          Text('No active membership',
                              style: t.headlineSmall
                                  ?.copyWith(color: FnColors.white)),
                          const SizedBox(height: FnSpace.xs),
                          Text('Visit the front desk to start or renew a plan.',
                              style: t.bodySmall?.copyWith(
                                  color:
                                      FnColors.white.withValues(alpha: 0.7))),
                        ] else ...[
                          Text(ms['plan_name'] as String,
                              style: t.headlineSmall
                                  ?.copyWith(color: FnColors.white)),
                          const SizedBox(height: FnSpace.md),
                          Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                    ms['status'] == 'active'
                                        ? '${ms['days_remaining']}'
                                        : '—',
                                    style: t.headlineMedium?.copyWith(
                                        color: FnColors.lime, fontSize: 40)),
                                const SizedBox(width: FnSpace.sm),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                      ms['status'] == 'active'
                                          ? 'days left'
                                          : titleCase(ms['status'] as String),
                                      style: t.bodyMedium
                                          ?.copyWith(color: FnColors.white)),
                                ),
                                const Spacer(),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                      'Ends ${dateLabel(ms['end_date'])}',
                                      style: t.bodySmall?.copyWith(
                                          color: FnColors.white
                                              .withValues(alpha: 0.7))),
                                ),
                              ]),
                        ],
                      ]),
                ),
                if (ref.watch(workspaceProvider)?.hasFeature('qr_attendance') ??
                    false) ...[
                  const SizedBox(height: FnSpace.md),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: FnColors.lime,
                          foregroundColor: FnColors.ink,
                        ),
                        icon: const Icon(Icons.qr_code_scanner, size: 18),
                        label: const Text('Scan Gym QR'),
                        onPressed: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const MemberScanGymQrScreen(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: FnSpace.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.qr_code_2, size: 18),
                        label: const Text('My QR card'),
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => const MemberQrSheet(),
                        ),
                      ),
                    ),
                  ]),
                ],
                if (pending > 0) ...[
                  const SizedBox(height: FnSpace.md),
                  Card(
                    color: FnColors.warning.withValues(alpha: 0.07),
                    child: ListTile(
                      leading: const Icon(Icons.account_balance_wallet_outlined,
                          color: FnColors.warning),
                      title:
                          Text('Balance due ${money(pending, currency: cur)}'),
                      subtitle: const Text(
                          'Pay at the front desk. Your receipt will appear in Payments.'),
                      onTap: () => onOpen('payments'),
                    ),
                  ),
                ],
                if (d['pt_today'] != null) ...[
                  const SectionHeader("Today's workout from your trainer"),
                  PtWorkoutCard(
                      session: d['pt_today'] as Json,
                      onChanged: () => ref.invalidate(memberHomeProvider)),
                ] else if (d['trainer'] != null) ...[
                  const SizedBox(height: FnSpace.md),
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                          backgroundColor: FnColors.lime50,
                          child: Icon(Icons.sports_gymnastics,
                              color: FnColors.ink)),
                      title: Text('Your trainer: ${d['trainer']['name']}'),
                      subtitle: const Text(
                          'Workouts your trainer sends will appear here.'),
                    ),
                  ),
                ],
                const SectionHeader('Activity'),
                StatGrid(children: [
                  StatCard(
                      label: 'Visits this month',
                      value: '${att['visits_this_month']}',
                      icon: Icons.event_available_outlined,
                      onTap: () => onOpen('visits')),
                  StatCard(
                      label: 'Last visit',
                      value: att['last_visit'] == null
                          ? '—'
                          : DateFormat('d MMM')
                              .format(parseDate(att['last_visit'])!),
                      icon: Icons.history),
                ]),
                if (d['workout_plan'] != null) ...[
                  const SectionHeader('Workout'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.fitness_center),
                      title: Text(d['workout_plan']['name'] as String),
                      subtitle: Text(d['trainer'] == null
                          ? 'Assigned by your gym'
                          : 'Trainer: ${d['trainer']['name']}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => onOpen('workout'),
                    ),
                  ),
                ],
                if (anns.isNotEmpty) ...[
                  const SectionHeader('From your gym'),
                  ListCard(children: [
                    for (final a in anns)
                      ListTile(
                        title: Text(a['title'] as String),
                        subtitle:
                            Text('${a['body']}\n${dateLabel(a['created_at'])}'),
                        isThreeLine: true,
                      ),
                  ]),
                ],
                const SectionHeader('Your gym'),
                ListCard(children: [
                  KeyValueRow('Gym', gym['name'] as String),
                  if (gym['phone'] != null)
                    KeyValueRow('Phone', gym['phone'] as String),
                  if (gym['address'] != null)
                    KeyValueRow('Address', gym['address'] as String),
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
        empty: const EmptyState(
            icon: Icons.card_membership, title: 'No memberships yet'),
        builder: (list) => ListView.separated(
          padding: const EdgeInsets.all(FnSpace.lg),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
          itemBuilder: (_, i) {
            final s = list[i];
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(FnSpace.lg),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(s['plan_name'] as String,
                                style: t.titleMedium)),
                        StatusBadge(s['effective_status'] as String),
                      ]),
                      const SizedBox(height: FnSpace.xs),
                      Text(
                          '${dateLabel(s['start_date'])} – ${dateLabel(s['end_date'])} · ${s['duration_days']} days',
                          style: t.bodySmall),
                      const SizedBox(height: FnSpace.md),
                      const Divider(),
                      KeyValueRow('Price', money(s['price'], currency: cur)),
                      if (toNum(s['discount']) > 0)
                        KeyValueRow(
                            'Discount', money(s['discount'], currency: cur)),
                      KeyValueRow(
                          'Paid', money(s['amount_paid'], currency: cur)),
                      KeyValueRow(
                          'Balance', money(s['balance_due'], currency: cur),
                          valueStyle: toNum(s['balance_due']) > 0
                              ? t.bodyMedium?.copyWith(
                                  color: FnColors.warning,
                                  fontWeight: FontWeight.w600)
                              : null),
                      if ((s['extended_days'] as int? ?? 0) > 0)
                        KeyValueRow('Extended', '${s['extended_days']} days'),
                      if ((s['total_frozen_days'] as int? ?? 0) > 0)
                        KeyValueRow('Frozen', '${s['total_frozen_days']} days'),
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
        empty: const EmptyState(
            icon: Icons.event_available_outlined,
            title: 'No visits yet',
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
              StatCard(
                  label: 'Recent visits',
                  value: '${list.length}',
                  caption: 'Last 120 shown'),
            ]),
            const SizedBox(height: FnSpace.md),
            ListCard(children: [
              for (final a in list)
                ListTile(
                  dense: true,
                  title: Text(DateFormat('EEE, d MMM yyyy')
                      .format(parseDate(a['check_in_at'])!)),
                  subtitle: Text(
                      '${timeLabel(a['check_in_at'])}'
                      '${a['check_out_at'] == null ? '' : ' – ${timeLabel(a['check_out_at'])}'}',
                      style: t.bodySmall),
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
    final pt = ref.watch(memberPtSessionsProvider);
    final t = Theme.of(context).textTheme;
    final sessions = pt.valueOrNull ?? const <Json>[];
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(memberPtSessionsProvider);
        await ref.refresh(memberWorkoutProvider.future);
      },
      child: AsyncView<Json?>(
        value: w,
        onRetry: () {
          ref.invalidate(memberWorkoutProvider);
          ref.invalidate(memberPtSessionsProvider);
        },
        builder: (d) {
          final plan = d?['plan'] as Json?;
          final ex = ((plan?['exercises'] as List?) ?? const []).cast<Json>();
          final byDay = <int, List<Json>>{};
          for (final e in ex) {
            byDay.putIfAbsent(e['day_of_week'] as int, () => []).add(e);
          }
          final today = DateTime.now().weekday;
          final days = byDay.keys.toList()..sort();
          return ListView(
              padding: const EdgeInsets.fromLTRB(
                  FnSpace.lg, FnSpace.md, FnSpace.lg, FnSpace.xxl),
              children: [
                if (sessions.isNotEmpty) ...[
                  const SectionHeader('From your trainer'),
                  for (final s in sessions.take(14))
                    Padding(
                      padding: const EdgeInsets.only(bottom: FnSpace.sm),
                      child: PtWorkoutCard(
                          session: s,
                          onChanged: () {
                            ref.invalidate(memberPtSessionsProvider);
                            ref.invalidate(memberHomeProvider);
                          }),
                    ),
                ],
                if (plan == null && sessions.isEmpty)
                  const EmptyState(
                      icon: Icons.fitness_center,
                      title: 'No workouts yet',
                      body:
                          'Your trainer will assign a plan or send daily workouts. They will appear here.'),
                if (plan != null) ...[
                  SectionHeader('Weekly plan · ${plan['name']}'),
                  Text(
                    [
                      if (plan['level'] != null)
                        titleCase(plan['level'] as String),
                      if (plan['goal'] != null) plan['goal'],
                      if (d!['trainer'] != null)
                        'Trainer: ${d['trainer']['name']}'
                    ].join(' · '),
                    style: t.bodySmall,
                  ),
                  if (d['trainer_notes'] != null) ...[
                    const SizedBox(height: FnSpace.md),
                    Card(
                        child: Padding(
                            padding: const EdgeInsets.all(FnSpace.lg),
                            child: Text(d['trainer_notes'] as String))),
                  ],
                  if (days.isEmpty)
                    const EmptyState(title: 'No exercises in this plan yet'),
                  for (final day in days) ...[
                    SectionHeader(day == today
                        ? '${weekdays[day - 1]} · Today'
                        : weekdays[day - 1]),
                    ListCard(children: [
                      for (final e in byDay[day]!)
                        ListTile(
                          title: Text(e['name'] as String),
                          subtitle: Text(
                            [
                              if (e['sets'] != null) '${e['sets']} sets',
                              if (e['reps'] != null) '${e['reps']} reps',
                              if (e['duration_minutes'] != null)
                                '${e['duration_minutes']} min',
                              if (e['rest_seconds'] != null)
                                'rest ${e['rest_seconds']}s',
                              if (e['instructions'] != null) e['instructions'],
                            ].join(' · '),
                            style: t.bodySmall,
                          ),
                        ),
                    ]),
                  ],
                ],
              ]);
        },
      ),
    );
  }
}

/// A workout the trainer sent. The member marks it done or missed, with an optional note back.
class PtWorkoutCard extends ConsumerWidget {
  const PtWorkoutCard(
      {super.key, required this.session, required this.onChanged});

  final Json session;
  final VoidCallback onChanged;

  Future<void> _mark(BuildContext context, WidgetRef ref, String status) async {
    final c = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(status == 'done' ? 'Nice work!' : 'Missed this one?'),
        content: TextField(
          controller: c,
          maxLength: 500,
          decoration: InputDecoration(
              labelText: 'Note for your trainer (optional)',
              hintText: status == 'done'
                  ? 'e.g. Squats felt heavy'
                  : 'e.g. Was travelling'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Back')),
          FilledButton(
              onPressed: () => Navigator.pop(d, c.text.trim()),
              child: const Text('Send')),
        ],
      ),
    );
    c.dispose();
    if (note == null || !context.mounted) return;
    await runAction(
      context,
      () => ref.read(apiProvider).post<Json>(
          '/me/member/pt-sessions/${session['id']}/feedback',
          body: {'status': status, 'feedback': note.isEmpty ? null : note}),
      success: 'Sent to your trainer',
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final status = session['status'] as String;
    final isToday = session['session_date'] == isoDate(DateTime.now());
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FnSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                  color: FnColors.ink,
                  borderRadius: BorderRadius.circular(FnRadius.sm)),
              child: const Icon(Icons.fitness_center,
                  color: FnColors.lime, size: 18),
            ),
            const SizedBox(width: FnSpace.md),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(session['title'] as String, style: t.titleSmall),
                    Text(
                        '${isToday ? 'Today' : dateLabel(session['session_date'])}'
                        '${session['trainer'] == null ? '' : ' · ${session['trainer']}'}',
                        style: t.bodySmall),
                  ]),
            ),
            if (status != 'planned')
              StatusBadge(status == 'done' ? 'completed' : 'expired',
                  label: titleCase(status)),
          ]),
          const SizedBox(height: FnSpace.md),
          Text(session['workout'] as String,
              style: t.bodyMedium?.copyWith(height: 1.5)),
          if ((session['notes'] as String?)?.isNotEmpty ?? false) ...[
            const SizedBox(height: FnSpace.sm),
            Text('Trainer note: ${session['notes']}', style: t.bodySmall),
          ],
          if ((session['member_feedback'] as String?)?.isNotEmpty ?? false) ...[
            const SizedBox(height: FnSpace.sm),
            Text('You: ${session['member_feedback']}', style: t.bodySmall),
          ],
          if (status == 'planned') ...[
            const SizedBox(height: FnSpace.md),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Done'),
                  onPressed: () => _mark(context, ref, 'done'),
                ),
              ),
              const SizedBox(width: FnSpace.sm),
              Expanded(
                child: OutlinedButton(
                    onPressed: () => _mark(context, ref, 'missed'),
                    child: const Text('Missed')),
              ),
            ]),
          ],
        ]),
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
        empty: const EmptyState(
            icon: Icons.receipt_long_outlined, title: 'No payments yet'),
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
                    style: t.titleMedium?.copyWith(
                        decoration:
                            reversed ? TextDecoration.lineThrough : null)),
                subtitle: Text(
                    'Receipt ${p['receipt_no'] ?? '—'} · ${titleCase(p['method'] as String)} · ${dateLabel(p['paid_at'])}',
                    style: t.bodySmall),
                trailing: toNum(p['refunded_amount']) > 0
                    ? StatusBadge('pending',
                        label:
                            'Refunded ${money(p['refunded_amount'], currency: cur)}')
                    : StatusBadge(p['status'] as String),
              ),
            );
          },
        ),
      ),
    );
  }
}
