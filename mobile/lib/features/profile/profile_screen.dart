import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/env.dart';
import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';

final fitnestPlanProvider = FutureProvider.autoDispose<Json>(
    (ref) => ref.watch(apiProvider).get<Json>('/subscription'));

final memberProfileProvider = FutureProvider.autoDispose<Json>(
    (ref) => ref.watch(apiProvider).get<Json>('/me/member/profile'));

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(sessionProvider).me;
    if (me == null) return const Scaffold(body: LoadingState());
    final ws = me.active;
    final t = Theme.of(context).textTheme;
    final isMember = ws?.role == 'member';
    final memberProfile = isMember ? ref.watch(memberProfileProvider) : null;

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Avatar(me.fullName, size: 56),
          const SizedBox(width: 16),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(me.fullName, style: t.headlineSmall),
              Text(
                  [
                    if (me.phone != null) me.phone!,
                    if (me.email != null) me.email!
                  ].join(' · '),
                  style: t.bodySmall),
            ]),
          ),
        ]),
        if (ws != null) ...[
          const SectionHeader('Current workspace'),
          ListCard(children: [
            KeyValueRow('Gym', ws.gymName),
            KeyValueRow('Role', titleCase(ws.role)),
            if (ws.role != 'member' && ws.subscriptionStatus != null)
              KeyValueRow('${Env.appName} subscription',
                  titleCase(ws.subscriptionStatus!)),
          ]),
        ],
        if (ws != null && ws.isOwner) ...[
          SectionHeader('Your ${Env.appName} plan'),
          ref.watch(fitnestPlanProvider).when(
                loading: () => const LoadingState(),
                error: (e, _) => ErrorState(
                    error: e,
                    onRetry: () => ref.invalidate(fitnestPlanProvider)),
                data: (sub) => _PlanCard(sub: sub),
              ),
        ],
        if (memberProfile != null) ...[
          const SectionHeader('Member details'),
          memberProfile.when(
            loading: () => const LoadingState(),
            error: (e, _) => ErrorState(
                error: e, onRetry: () => ref.invalidate(memberProfileProvider)),
            data: (p) => ListCard(children: [
              KeyValueRow('Member ID', p['member_code'] as String),
              KeyValueRow('Joined', dateLabel(p['joined_on'])),
              KeyValueRow('Date of birth', dateLabel(p['date_of_birth'])),
              KeyValueRow(
                  'Emergency contact',
                  p['emergency_contact_name'] == null
                      ? '—'
                      : '${p['emergency_contact_name']} ${p['emergency_contact_phone'] ?? ''}'),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('To update your details, ask your gym’s front desk.',
                style: t.bodySmall),
          ),
        ],
        const SectionHeader('Account'),
        ListCard(children: [
          if (me.workspaces.length > 1)
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('Switch gym or role'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/workspaces'),
            ),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Change password'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/change-password'),
          ),
          ListTile(
            leading: const Icon(Icons.devices_other),
            title: const Text('Sign out of all devices'),
            onTap: () async {
              final ok = await confirmAction(context,
                  title: 'Sign out everywhere?',
                  message:
                      'You will be signed out on every phone and browser, including this one.',
                  confirmLabel: 'Sign out everywhere',
                  destructive: true);
              if (ok)
                await ref
                    .read(sessionProvider.notifier)
                    .logout(everywhere: true);
            },
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Sign out'),
            onTap: () => ref.read(sessionProvider.notifier).logout(),
          ),
        ]),
        const SizedBox(height: 24),
        Center(
            child: Text('${Env.appName} · version 1.0.0', style: t.bodySmall)),
      ]),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.sub});

  final Json sub;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final plan = sub['plan'] as Json;
    final flags =
        ((sub['feature_flags'] as List?) ?? const []).cast<String>().toSet();
    final all =
        ((sub['all_features'] as Map?) ?? const {}).cast<String, dynamic>();
    final quotas =
        ((sub['quotas'] as Map?) ?? const {}).cast<String, dynamic>();
    final ai = quotas['ai_questions'] as Map?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(plan['name'] as String, style: t.titleLarge)),
            StatusBadge(sub['status'] as String),
          ]),
          const SizedBox(height: 4),
          Text('Unlimited members and staff · member app included',
              style: t.bodySmall),
          const SizedBox(height: 12),
          for (final e in all.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Icon(
                    flags.contains(e.key)
                        ? Icons.check_circle
                        : Icons.lock_outline,
                    size: 18,
                    color: flags.contains(e.key)
                        ? FnColors.success
                        : FnColors.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${e.value}',
                      style: t.bodyMedium?.copyWith(
                          color:
                              flags.contains(e.key) ? null : FnColors.muted)),
                ),
                if (!flags.contains(e.key))
                  Text(planFor(e.key), style: t.bodySmall),
              ]),
            ),
          if (ai != null && ai['limit'] != null && toNum(ai['limit']) > 0) ...[
            const SizedBox(height: 12),
            Text('AI questions this month: ${ai['used']} of ${ai['limit']}',
                style: t.bodySmall),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: (toNum(ai['used']) / toNum(ai['limit']))
                    .clamp(0, 1)
                    .toDouble(),
                backgroundColor: FnColors.line,
                color: FnColors.lime600,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
              'To change your plan, use the ${Env.appName} website or contact support.',
              style: t.bodySmall),
        ]),
      ),
    );
  }
}
