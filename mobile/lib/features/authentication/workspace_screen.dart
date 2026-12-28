import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import 'session.dart';

/// Shown after sign-in for people with access to several gyms/roles, and reachable
/// from the profile menu to switch without signing out. The backend validates the choice.
class WorkspaceScreen extends ConsumerStatefulWidget {
  const WorkspaceScreen({super.key});

  @override
  ConsumerState<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends ConsumerState<WorkspaceScreen> {
  String? _busyId;

  Future<void> _pick(String id) async {
    setState(() => _busyId = id);
    await runAction(
        context, () => ref.read(sessionProvider.notifier).selectWorkspace(id));
    if (mounted) setState(() => _busyId = null);
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(sessionProvider).me;
    if (me == null) return const Scaffold(body: LoadingState());
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Workspaces'),
        automaticallyImplyLeading: me.active != null,
        actions: [
          TextButton(
              onPressed: () => ref.read(sessionProvider.notifier).logout(),
              child: const Text('Sign out')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(FnSpace.lg), children: [
        Text('Choose where to continue', style: t.headlineSmall),
        const SizedBox(height: FnSpace.xs),
        Text('Signed in as ${me.fullName}', style: t.bodySmall),
        const SizedBox(height: FnSpace.xl),
        if (me.workspaces.isEmpty)
          const EmptyState(
            icon: Icons.lock_outline,
            title: 'No active gym',
            body:
                'Your account is not linked to an active gym. Contact your gym if this is unexpected.',
          )
        else
          ListCard(children: [
            for (final w in me.workspaces)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: FnSpace.lg, vertical: FnSpace.xs),
                leading: Avatar(w.gymName),
                title: Text(w.gymName),
                subtitle: Text(titleCase(w.role), style: t.bodySmall),
                trailing: _busyId == w.id
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : me.active?.id == w.id
                        ? const Icon(Icons.check_circle,
                            color: FnColors.success, size: 20)
                        : const Icon(Icons.chevron_right),
                onTap: _busyId == null ? () => _pick(w.id) : null,
              ),
          ]),
      ]),
    );
  }
}
