import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import 'gym_providers.dart';

/// Top bar used on every role's home: gym identity + workspace switcher, notifications, profile.
class WorkspaceAppBar extends ConsumerWidget implements PreferredSizeWidget {
  const WorkspaceAppBar({super.key, this.title});

  final String? title;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(sessionProvider).me;
    final ws = me?.active;
    final unread = ref.watch(unreadCountProvider).valueOrNull ?? 0;
    final t = Theme.of(context).textTheme;
    final canSwitch = (me?.workspaces.length ?? 0) > 1;
    return AppBar(
      toolbarHeight: 60,
      titleSpacing: FnSpace.lg,
      title: InkWell(
        borderRadius: BorderRadius.circular(FnRadius.sm),
        onTap: canSwitch ? () => context.push('/workspaces') : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Avatar(ws?.gymName ?? '?', size: 34),
            const SizedBox(width: FnSpace.md),
            Flexible(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title ?? ws?.gymName ?? '',
                        style: t.titleMedium, overflow: TextOverflow.ellipsis),
                    Text(titleCase(ws?.role ?? ''), style: t.bodySmall),
                  ]),
            ),
            if (canSwitch)
              const Icon(Icons.unfold_more, size: 18, color: FnColors.muted),
          ]),
        ),
      ),
      actions: [
        IconButton(
          tooltip: 'Notifications',
          onPressed: () => context.push('/notifications'),
          icon: Badge(
            isLabelVisible: unread > 0,
            backgroundColor: FnColors.danger,
            label: Text(unread > 99 ? '99+' : '$unread'),
            child: const Icon(Icons.notifications_none),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: FnSpace.md),
          child: IconButton(
            tooltip: 'Profile',
            onPressed: () => context.push('/profile'),
            icon: CircleAvatar(
              radius: 15,
              backgroundColor: FnColors.paper,
              child: Text(initials(me?.fullName ?? ''),
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: FnColors.ink)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Wraps a role home body with the read-only banner when the subscription is inactive.
class WorkspaceBody extends ConsumerWidget {
  const WorkspaceBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);
    return Column(children: [
      if (ws != null && !ws.writeAllowed && ws.role != 'member')
        ReadOnlyBanner(status: ws.subscriptionStatus),
      Expanded(child: child),
    ]);
  }
}
