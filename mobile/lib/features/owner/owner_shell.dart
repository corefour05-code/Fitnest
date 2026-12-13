import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/bar_chart.dart';
import '../../core/widgets/widgets.dart';
import '../attendance/attendance_screen.dart';
import '../authentication/session.dart';
import '../common/app_chrome.dart';
import '../common/module_grid.dart';
import '../members/members_list_screen.dart';

final ownerDashboardProvider = FutureProvider.autoDispose<Json>((ref) => ref
    .watch(apiProvider)
    .getCached<Json>('/reports/dashboard', query: {'preset': 'month'}, scope: ref.watch(cacheScopeProvider)));

final expiringSoonProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final r = await ref.watch(apiProvider).get<Json>('/members',
      query: {'expiring_within_days': 7, 'sort': 'membership_end_date', 'page_size': 6});
  return (r['items'] as List).cast<Json>();
});

class OwnerShell extends ConsumerStatefulWidget {
  const OwnerShell({super.key});

  @override
  ConsumerState<OwnerShell> createState() => _OwnerShellState();
}

class _OwnerShellState extends ConsumerState<OwnerShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const WorkspaceAppBar(),
      body: WorkspaceBody(
        child: IndexedStack(index: _tab, children: const [
          OwnerDashboard(),
          MembersListScreen(),
          AttendanceScreen(embedded: true),
          MoreTab(),
        ]),
      ),
      // Owner-only AI assistant (chat + voice about this gym's data).
      floatingActionButton: _tab == 0
          ? FloatingActionButton.extended(
              heroTag: 'assistant',
              onPressed: () => context.push('/assistant'),
              backgroundColor: FnColors.ink,
              foregroundColor: FnColors.lime,
              icon: const Icon(Icons.graphic_eq),
              label: const Text('Ask AI'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.space_dashboard_outlined), selectedIcon: Icon(Icons.space_dashboard), label: 'Overview'),
          NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Members'),
          NavigationDestination(icon: Icon(Icons.how_to_reg_outlined), selectedIcon: Icon(Icons.how_to_reg), label: 'Check-in'),
          NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view), label: 'Manage'),
        ],
      ),
    );
  }
}

/// Owner overview. Every figure comes from the API; "Collections" is money received, not profit.
class OwnerDashboard extends ConsumerWidget {
  const OwnerDashboard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dash = ref.watch(ownerDashboardProvider);
    final ws = ref.watch(workspaceProvider)!;
    final me = ref.watch(sessionProvider).me!;
    final t = Theme.of(context).textTheme;
    final cur = ws.currency;
    final hour = DateTime.now().hour;
    final greeting = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');

    return RefreshIndicator(
      onRefresh: () {
        ref.invalidate(expiringSoonProvider);
        return ref.refresh(ownerDashboardProvider.future);
      },
      child: AsyncView<Json>(
        value: dash,
        onRetry: () => ref.invalidate(ownerDashboardProvider),
        builder: (d) {
          final members = d['members'] as Json;
          final coll = d['collections'] as Json;
          final att = d['attendance'] as Json;
          final out = d['outstanding'] as Json;
          final enq = d['enquiries'] as Json;
          final charts = d['charts'] as Json;
          final monthly = (charts['monthly_collections'] as List).cast<Json>();
          final expiring = ref.watch(expiringSoonProvider).valueOrNull ?? const <Json>[];
          return ListView(padding: const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl), children: [
            Text('$greeting, ${me.fullName.split(' ').first}', style: t.headlineSmall),
            Text(DateFormat('EEEE, d MMMM').format(DateTime.now()), style: t.bodySmall),
            if (!ws.onboardingCompleted) ...[
              const SizedBox(height: FnSpace.lg),
              Card(
                color: FnColors.lime50,
                child: ListTile(
                  leading: const Icon(Icons.flag_outlined, color: FnColors.ink),
                  title: const Text('Finish setting up your gym'),
                  subtitle: const Text('Add plans, staff and your first members.'),
                  onTap: () => context.push('/manage/plans'),
                ),
              ),
            ],
            const SectionHeader('Today'),
            StatGrid(children: [
              StatCard(label: 'Check-ins', value: '${att['today']}', caption: '${att['inside_now']} in the gym now',
                  icon: Icons.login),
              StatCard(label: 'Collected today', value: money(coll['today'], currency: cur), icon: Icons.payments_outlined),
            ]),
            const SectionHeader('This month'),
            StatGrid(children: [
              StatCard(label: 'Active members', value: '${members['active']}', caption: '${members['total']} total',
                  icon: Icons.people_outline),
              StatCard(label: 'Collections', value: money(coll['this_month'], currency: cur),
                  caption: 'Money received', icon: Icons.account_balance_wallet_outlined),
              StatCard(
                label: 'Outstanding',
                value: money(out['total'], currency: cur),
                caption: '${out['count']} memberships',
                icon: Icons.pending_actions_outlined,
                tone: toNum(out['total']) > 0 ? FnColors.warning : null,
                onTap: ws.can('payments.view') ? () => context.push('/manage/payments') : null,
              ),
              StatCard(label: 'New members', value: '${members['new_registrations']}', icon: Icons.person_add_alt),
              StatCard(label: 'Expired', value: '${members['expired']}', icon: Icons.event_busy_outlined,
                  tone: (members['expired'] as int) > 0 ? FnColors.danger : null),
              StatCard(
                label: 'Follow-ups due',
                value: '${enq['follow_ups_due']}',
                caption: '${enq['open']} open enquiries',
                icon: Icons.contact_phone_outlined,
                onTap: () => context.push('/manage/enquiries'),
              ),
            ]),
            if (monthly.isNotEmpty) ...[
              const SectionHeader('Collections, last 6 months'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(FnSpace.lg),
                  child: SimpleBarChart(
                    values: [for (final m in monthly) toNum(m['collections'])],
                    labels: [for (final m in monthly) DateFormat('MMM').format(DateTime.parse('${m['month']}-01'))],
                    format: (v) => money(v, currency: cur),
                  ),
                ),
              ),
            ],
            if (expiring.isNotEmpty) ...[
              SectionHeader('Renewals due in 7 days (${d['upcoming_renewals_7d']})'),
              ListCard(children: [
                for (final e in expiring)
                  ListTile(
                    dense: true,
                    onTap: () => context.push('/manage/members/${e['id']}'),
                    title: Text('${e['full_name']}'),
                    subtitle: Text('${e['member_code']} · ${e['phone']}'),
                    trailing: Text('Ends ${dateLabel(e['membership_end_date'])}', style: t.bodySmall),
                  ),
              ]),
            ],
            const SectionHeader('Manage'),
            const ModuleGrid(),
          ]);
        },
      ),
    );
  }
}
