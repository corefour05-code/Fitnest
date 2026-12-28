import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/tokens.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';

class Module {
  const Module(this.route, this.label, this.icon, this.permission,
      {this.color = FnColors.ink, this.feature});

  final String route;
  final String label;
  final IconData icon;
  final String permission;
  final Color color;

  /// Plan feature needed (null = every plan).
  final String? feature;
}

const managementModules = [
  Module('/manage/plans', 'Membership plans', Icons.card_membership,
      'plans.manage',
      color: FnColors.violet),
  Module(
      '/manage/payments', 'Payments', Icons.payments_outlined, 'payments.view',
      color: FnColors.success),
  Module('/manage/attendance', 'Attendance', Icons.event_available_outlined,
      'attendance.view',
      color: FnColors.blue),
  Module('/manage/enquiries', 'Enquiries', Icons.contact_phone_outlined,
      'enquiries.manage',
      color: FnColors.orange),
  Module(
      '/manage/workouts', 'Workouts', Icons.fitness_center, 'workouts.manage',
      color: FnColors.pink, feature: 'workouts'),
  Module('/manage/staff', 'Staff', Icons.badge_outlined, 'staff.view',
      color: FnColors.teal),
  Module(
      '/manage/expenses', 'Expenses', Icons.receipt_outlined, 'expenses.view',
      color: FnColors.warning, feature: 'expenses'),
  Module('/manage/reports', 'Reports', Icons.bar_chart, 'reports.view',
      color: FnColors.blue),
];

/// Only modules the current person may open are shown; the API enforces the same rules.
/// Owners who train members also get "My clients" (staff trainers have it as a tab).
List<Module> visibleModules(ActiveWorkspace ws) => [
      if (ws.isTrainer && ws.role == 'owner')
        const Module(
            '/trainer/clients', 'My clients', Icons.sports_gymnastics, '',
            color: FnColors.lime600),
      ...managementModules.where((m) => ws.can(m.permission)),
    ];

class ModuleGrid extends ConsumerWidget {
  const ModuleGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider)!;
    final mods = visibleModules(ws);
    if (mods.isEmpty) {
      return const EmptyState(
          icon: Icons.lock_outline,
          title: 'No modules assigned',
          body: 'Ask the gym owner to grant you access.');
    }
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 600 ? 4 : 2;
      final w = (c.maxWidth - (cols - 1) * FnSpace.md) / cols;
      return Wrap(spacing: FnSpace.md, runSpacing: FnSpace.md, children: [
        for (final m in mods)
          SizedBox(
              width: w,
              child: _ModuleTile(m,
                  locked: m.feature != null && !ws.hasFeature(m.feature!))),
      ]);
    });
  }
}

class _ModuleTile extends StatelessWidget {
  const _ModuleTile(this.m, {required this.locked});

  final Module m;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final color = locked ? FnColors.muted : m.color;
    return Card(
      child: InkWell(
        borderRadius: FnRadius.card,
        onTap: () {
          if (!locked) {
            context.push(m.route);
            return;
          }
          showModalBottomSheet<void>(
            context: context,
            builder: (_) => SizedBox(
              height: 360,
              child: LockedFeature(
                  title: m.label, planNeeded: planFor(m.feature!)),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(FnSpace.lg),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(FnRadius.sm)),
                child: Icon(m.icon, size: 22, color: color),
              ),
              const Spacer(),
              if (locked)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: FnColors.ink,
                      borderRadius: BorderRadius.circular(12)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.lock, size: 10, color: FnColors.lime),
                    const SizedBox(width: 3),
                    Text(planFor(m.feature!),
                        style: const TextStyle(
                            color: FnColors.lime,
                            fontSize: 10,
                            fontWeight: FontWeight.w700)),
                  ]),
                ),
            ]),
            const SizedBox(height: FnSpace.md),
            Text(m.label,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(color: locked ? FnColors.muted : null)),
          ]),
        ),
      ),
    );
  }
}

class MoreTab extends StatelessWidget {
  const MoreTab({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(FnSpace.lg),
        children: const [ModuleGrid()],
      );
}
