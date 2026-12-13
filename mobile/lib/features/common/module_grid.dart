import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/tokens.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';

class Module {
  const Module(this.route, this.label, this.icon, this.permission);

  final String route;
  final String label;
  final IconData icon;
  final String permission;
}

const managementModules = [
  Module('/manage/plans', 'Membership plans', Icons.card_membership, 'plans.manage'),
  Module('/manage/payments', 'Payments', Icons.payments_outlined, 'payments.view'),
  Module('/manage/attendance', 'Attendance', Icons.event_available_outlined, 'attendance.view'),
  Module('/manage/enquiries', 'Enquiries', Icons.contact_phone_outlined, 'enquiries.manage'),
  Module('/manage/workouts', 'Workouts', Icons.fitness_center, 'workouts.manage'),
  Module('/manage/staff', 'Staff', Icons.badge_outlined, 'staff.view'),
  Module('/manage/expenses', 'Expenses', Icons.receipt_outlined, 'expenses.view'),
  Module('/manage/reports', 'Reports', Icons.bar_chart, 'reports.view'),
];

/// Only modules the current person may open are shown; the API enforces the same rules.
List<Module> visibleModules(ActiveWorkspace ws) => managementModules.where((m) => ws.can(m.permission)).toList();

class ModuleGrid extends ConsumerWidget {
  const ModuleGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider)!;
    final mods = visibleModules(ws);
    if (mods.isEmpty) {
      return const EmptyState(icon: Icons.lock_outline, title: 'No modules assigned',
          body: 'Ask the gym owner to grant you access.');
    }
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 600 ? 4 : 2;
      final w = (c.maxWidth - (cols - 1) * FnSpace.md) / cols;
      return Wrap(spacing: FnSpace.md, runSpacing: FnSpace.md, children: [
        for (final m in mods)
          SizedBox(
            width: w,
            child: Card(
              child: InkWell(
                borderRadius: FnRadius.card,
                onTap: () => context.push(m.route),
                child: Padding(
                  padding: const EdgeInsets.all(FnSpace.lg),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: FnColors.lime50, borderRadius: BorderRadius.circular(FnRadius.sm)),
                      child: Icon(m.icon, size: 20, color: FnColors.ink),
                    ),
                    const SizedBox(height: FnSpace.md),
                    Text(m.label, style: Theme.of(context).textTheme.titleSmall),
                  ]),
                ),
              ),
            ),
          ),
      ]);
    });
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
