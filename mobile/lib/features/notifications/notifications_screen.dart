import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../common/gym_providers.dart';

final inboxProvider = FutureProvider.autoDispose<Json>((ref) => ref
    .watch(apiProvider)
    .get<Json>('/notifications', query: {'page_size': 50}));

const _icons = <String, IconData>{
  'membership': Icons.card_membership,
  'payment': Icons.payments_outlined,
  'announcement': Icons.campaign_outlined,
  'workout': Icons.fitness_center,
  'enquiry': Icons.contact_phone_outlined,
  'subscription': Icons.workspace_premium_outlined,
};

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inbox = ref.watch(inboxProvider);
    final ws = ref.watch(workspaceProvider);
    final api = ref.read(apiProvider);
    final t = Theme.of(context).textTheme;
    void reload() {
      ref.invalidate(inboxProvider);
      ref.invalidate(unreadCountProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Notifications'), actions: [
        TextButton(
          onPressed: () async {
            await runAction(
                context, () => api.post<Json>('/notifications/read-all'));
            reload();
          },
          child: const Text('Mark all read'),
        ),
      ]),
      floatingActionButton:
          ws != null && ws.can('notifications.send') && ws.writeAllowed
              ? FloatingActionButton.extended(
                  backgroundColor: FnColors.lime,
                  foregroundColor: FnColors.ink,
                  icon: const Icon(Icons.campaign_outlined),
                  label: const Text('Announce'),
                  onPressed: () => _announce(context, ref),
                )
              : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(inboxProvider.future),
        child: AsyncView<Json>(
          value: inbox,
          onRetry: reload,
          isEmpty: (d) => (d['items'] as List).isEmpty,
          empty: const EmptyState(
              icon: Icons.notifications_none, title: 'You are all caught up'),
          builder: (d) {
            final items = (d['items'] as List).cast<Json>();
            return ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final n = items[i];
                final unread = n['read_at'] == null;
                return ListTile(
                  tileColor:
                      unread ? FnColors.lime50.withValues(alpha: 0.5) : null,
                  leading: Icon(
                      _icons[n['category']] ?? Icons.notifications_none,
                      color: unread ? FnColors.ink : FnColors.muted),
                  title: Text(n['title'] as String,
                      style: TextStyle(
                          fontWeight:
                              unread ? FontWeight.w600 : FontWeight.w400)),
                  subtitle: Text(
                      '${n['body']}\n${dateTimeLabel(n['created_at'])}',
                      style: t.bodySmall),
                  isThreeLine: true,
                  onTap: unread
                      ? () async {
                          await runAction(
                              context,
                              () => api.post<Json>(
                                  '/notifications/${n['id']}/read'));
                          reload();
                        }
                      : null,
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _announce(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController();
    final body = TextEditingController();
    String audience = 'all';
    final key = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('New announcement'),
          content: Form(
            key: key,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextFormField(
                    controller: title,
                    decoration: const InputDecoration(labelText: 'Title'),
                    validator: (v) =>
                        (v ?? '').trim().length < 2 ? 'Required' : null),
                const SizedBox(height: FnSpace.md),
                TextFormField(
                    controller: body,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: 'Message'),
                    validator: (v) =>
                        (v ?? '').trim().length < 2 ? 'Required' : null),
                const SizedBox(height: FnSpace.md),
                DropdownButtonFormField<String>(
                  value: audience,
                  decoration: const InputDecoration(labelText: 'Send to'),
                  items: const [
                    DropdownMenuItem(
                        value: 'all',
                        child: Text('Everyone (members and staff)')),
                    DropdownMenuItem(
                        value: 'members', child: Text('Members only')),
                    DropdownMenuItem(value: 'staff', child: Text('Staff only')),
                  ],
                  onChanged: (v) => set(() => audience = v!),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) Navigator.pop(d, true);
              },
              child: const Text('Send'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && context.mounted) {
      await runAction(
        context,
        () => ref.read(apiProvider).post<Json>('/announcements', body: {
          'title': title.text.trim(),
          'body': body.text.trim(),
          'audience': audience
        }),
        success: audience == 'all'
            ? 'Sent to everyone. They will see it under the bell icon.'
            : 'Sent. Recipients will see it under the bell icon.',
      );
      ref.invalidate(unreadCountProvider);
    }
    title.dispose();
    body.dispose();
  }
}
