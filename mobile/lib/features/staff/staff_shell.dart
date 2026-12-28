import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../attendance/attendance_screen.dart';
import '../authentication/session.dart';
import '../common/app_chrome.dart';
import '../common/module_grid.dart';
import '../members/members_list_screen.dart';
import '../trainer/my_clients_screen.dart';

final staffMeProvider = FutureProvider.autoDispose<Json>(
    (ref) => ref.watch(apiProvider).get<Json>('/staff/me'));

final staffClockProvider = FutureProvider.autoDispose<List<Json>>((ref) async =>
    (await ref.watch(apiProvider).get<List<dynamic>>('/staff/me/attendance'))
        .cast<Json>());

/// Staff see only what the owner has granted. Tabs are built from their permissions.
class StaffShell extends ConsumerStatefulWidget {
  const StaffShell({super.key});

  @override
  ConsumerState<StaffShell> createState() => _StaffShellState();
}

class _StaffShellState extends ConsumerState<StaffShell> {
  int _tab = 0;
  final _visited = <int>{0};
  final _lastRefresh = <int, DateTime>{};

  void _refreshTabIfStale(int i) {
    final now = DateTime.now();
    final last = _lastRefresh[i];
    if (last != null && now.difference(last).inSeconds < 8) return;
    _lastRefresh[i] = now;
    ref.invalidate(staffMeProvider);
    ref.invalidate(staffClockProvider);
    ref.invalidate(attendanceDayProvider);
    ref.invalidate(membersPageProvider);
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    final tabs = <(NavigationDestination, Widget Function())>[
      (
        const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Today'),
        () => const StaffHome()
      ),
      // Every staff login gets "PT clients" (shows "No PT clients" if none). "Members" lists everyone.
      (
        const NavigationDestination(
            icon: Icon(Icons.sports_gymnastics_outlined),
            selectedIcon: Icon(Icons.sports_gymnastics),
            label: 'PT clients'),
        () => const MyClientsScreen(filter: ClientFilter.pt)
      ),
      // A trainer who can't browse all members still needs their assigned general members.
      if (ws.isTrainer && !ws.can('members.view'))
        (
          const NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'My members'),
          () => const MyClientsScreen(filter: ClientFilter.general)
        ),
      if (ws.can('members.view'))
        (
          const NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'Members'),
          () => const MembersListScreen()
        ),
      if (ws.can('attendance.view'))
        (
          const NavigationDestination(
              icon: Icon(Icons.how_to_reg_outlined),
              selectedIcon: Icon(Icons.how_to_reg),
              label: 'Check-in'),
          () => const AttendanceScreen(embedded: true)
        ),
      if (visibleModules(ws).isNotEmpty)
        (
          const NavigationDestination(
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view),
              label: 'More'),
          () => const MoreTab()
        ),
    ];
    final index = _tab < tabs.length ? _tab : 0;
    return Scaffold(
      appBar: const WorkspaceAppBar(),
      body: WorkspaceBody(
        child: IndexedStack(
          index: index,
          children: [
            for (var i = 0; i < tabs.length; i++)
              _visited.contains(i)
                  ? RepaintBoundary(child: tabs[i].$2())
                  : const SizedBox.shrink(),
          ],
        ),
      ),
      bottomNavigationBar: tabs.length < 2
          ? null
          : NavigationBar(
              animationDuration: const Duration(milliseconds: 160),
              selectedIndex: index,
              onDestinationSelected: (i) {
                if (index == i) {
                  _refreshTabIfStale(i);
                  return;
                }
                final alreadyVisited = _visited.contains(i);
                setState(() {
                  _visited.add(i);
                  _tab = i;
                });
                if (alreadyVisited) _refreshTabIfStale(i);
              },
              destinations: [for (final t in tabs) t.$1],
            ),
    );
  }
}

class StaffHome extends ConsumerWidget {
  const StaffHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(staffMeProvider);
    final clock = ref.watch(staffClockProvider);
    final ws = ref.watch(workspaceProvider)!;
    final t = Theme.of(context).textTheme;
    final todayKey = isoDate(DateTime.now());
    final todayAtt = ws.can('attendance.view')
        ? ref.watch(attendanceDayProvider(todayKey))
        : null;

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(staffMeProvider);
        ref.invalidate(staffClockProvider);
        if (todayAtt != null) ref.invalidate(attendanceDayProvider(todayKey));
      },
      child: AsyncView<Json>(
        value: me,
        onRetry: () => ref.invalidate(staffMeProvider),
        builder: (profile) {
          final records = clock.valueOrNull ?? const <Json>[];
          final today =
              records.where((r) => r['work_date'] == todayKey).firstOrNull;
          final clockedIn =
              today?['check_in_at'] != null && today?['check_out_at'] == null;
          final done = today?['check_out_at'] != null;
          return ListView(
              padding: const EdgeInsets.fromLTRB(
                  FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl),
              children: [
                Text(
                    'Hello, ${(profile['full_name'] as String).split(' ').first}',
                    style: t.headlineSmall),
                Text(
                    '${profile['job_title']} · ${DateFormat('EEEE, d MMMM').format(DateTime.now())}',
                    style: t.bodySmall),
                const SizedBox(height: FnSpace.lg),
                Card(
                  color: FnColors.ink,
                  child: Padding(
                    padding: const EdgeInsets.all(FnSpace.lg),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('YOUR SHIFT',
                                  style: t.labelSmall
                                      ?.copyWith(color: FnColors.lime)),
                              const SizedBox(height: FnSpace.xs),
                              Text(
                                done
                                    ? 'Clocked out at ${timeLabel(today!['check_out_at'])}'
                                    : clockedIn
                                        ? 'Clocked in at ${timeLabel(today!['check_in_at'])}'
                                        : 'Not clocked in',
                                style: t.titleMedium
                                    ?.copyWith(color: FnColors.white),
                              ),
                            ]),
                      ),
                      if (!done && ws.writeAllowed)
                        FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: FnColors.lime,
                              foregroundColor: FnColors.ink),
                          onPressed: () async {
                            await runAction(
                                context,
                                () => ref.read(apiProvider).post<Json>(
                                    '/staff/me/clock/${clockedIn ? 'out' : 'in'}'),
                                success:
                                    clockedIn ? 'Clocked out' : 'Clocked in');
                            ref.invalidate(staffClockProvider);
                          },
                          child: Text(clockedIn ? 'Clock out' : 'Clock in'),
                        ),
                    ]),
                  ),
                ),
                if (todayAtt != null) ...[
                  const SectionHeader('Gym today'),
                  todayAtt.when(
                    loading: () => const LoadingState(),
                    error: (e, _) => e is ApiException && e.isForbidden
                        ? const SizedBox.shrink()
                        : ErrorState(error: e),
                    data: (rows) {
                      final valid =
                          rows.where((r) => r['is_voided'] != true).toList();
                      return StatGrid(children: [
                        StatCard(
                            label: 'Check-ins',
                            value: '${valid.length}',
                            icon: Icons.login),
                        StatCard(
                            label: 'In the gym now',
                            value:
                                '${valid.where((r) => r['check_out_at'] == null).length}',
                            icon: Icons.groups_outlined),
                      ]);
                    },
                  ),
                ],
                if (ws.can('members.create') || ws.can('enquiries.manage')) ...[
                  const SectionHeader('Quick actions'),
                  Row(children: [
                    if (ws.can('members.create'))
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.person_add_alt, size: 18),
                          label: const Text('New member'),
                          onPressed: ws.writeAllowed
                              ? () => context.push('/manage/members/new')
                              : null,
                        ),
                      ),
                    if (ws.can('members.create') && ws.can('enquiries.manage'))
                      const SizedBox(width: FnSpace.sm),
                    if (ws.can('enquiries.manage'))
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.contact_phone_outlined,
                              size: 18),
                          label: const Text('Enquiries'),
                          onPressed: () => context.push('/manage/enquiries'),
                        ),
                      ),
                  ]),
                ],
                if (ws.can('attendance.face_kiosk') &&
                    ws.hasFeature('face_attendance')) ...[
                  const SizedBox(height: FnSpace.sm),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: FnColors.ink,
                        foregroundColor: FnColors.lime),
                    icon: const Icon(Icons.face_retouching_natural, size: 18),
                    label: const Text('Open Face Kiosk'),
                    onPressed: () => context.push('/attendance/face-kiosk'),
                  ),
                ],
                if (ws.can('attendance.record') &&
                    ws.hasFeature('qr_attendance')) ...[
                  const SizedBox(height: FnSpace.sm),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    label: const Text('Scan member QR'),
                    onPressed: () => context.push('/attendance/qr-scan'),
                  ),
                ],
                const SectionHeader('Leave'),
                OutlinedButton.icon(
                  icon: const Icon(Icons.beach_access_outlined, size: 18),
                  label: const Text('Apply for leave'),
                  onPressed:
                      ws.writeAllowed ? () => _applyLeave(context, ref) : null,
                ),
              ]);
        },
      ),
    );
  }

  Future<void> _applyLeave(BuildContext context, WidgetRef ref) async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime.now().subtract(const Duration(days: 7)),
      lastDate: DateTime.now().add(const Duration(days: 180)),
    );
    if (range == null || !context.mounted) return;
    String type = 'casual';
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Leave request'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
                '${dateLabel(isoDate(range.start))} – ${dateLabel(isoDate(range.end))}'),
            const SizedBox(height: FnSpace.md),
            DropdownButtonFormField<String>(
              value: type,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [
                for (final l in const ['casual', 'sick', 'unpaid', 'other'])
                  DropdownMenuItem(value: l, child: Text(titleCase(l)))
              ],
              onChanged: (v) => set(() => type = v!),
            ),
            const SizedBox(height: FnSpace.md),
            TextField(
                controller: reason,
                decoration:
                    const InputDecoration(labelText: 'Reason (optional)')),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Submit')),
          ],
        ),
      ),
    );
    if (ok == true && context.mounted) {
      await runAction(
        context,
        () => ref.read(apiProvider).post<Json>('/staff/leaves', body: {
          'start_date': isoDate(range.start),
          'end_date': isoDate(range.end),
          'leave_type': type,
          'reason': reason.text.trim().isEmpty ? null : reason.text.trim(),
        }),
        success: 'Leave request sent to the owner',
      );
    }
    reason.dispose();
  }
}
