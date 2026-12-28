import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../owner/owner_shell.dart';

typedef MemberQuery = ({String q, String? status});

final membersPageProvider =
    FutureProvider.autoDispose.family<Json, MemberQuery>((ref, query) async {
  return ref.watch(apiProvider).get<Json>('/members', query: {
    'q': query.q,
    'status': query.status,
    'page_size': 100,
    'sort': query.status == 'active' ? 'membership_end_date' : '-created_at',
  });
});

const _filters = <(String?, String)>[
  (null, 'All'),
  ('active', 'Active'),
  ('expired', 'Expired'),
  ('frozen', 'Frozen'),
  ('none', 'No plan'),
  ('archived', 'Archived'),
];

/// Members tab for owners and permitted staff.
class MembersListScreen extends ConsumerStatefulWidget {
  const MembersListScreen({super.key});

  @override
  ConsumerState<MembersListScreen> createState() => _MembersListScreenState();
}

class _MembersListScreenState extends ConsumerState<MembersListScreen> {
  String _q = '';
  String? _status;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final query = (q: _q, status: _status);
    final page = ref.watch(membersPageProvider(query));
    return Scaffold(
      floatingActionButton: (ws?.can('members.create') ?? false)
          ? FloatingActionButton.extended(
              onPressed: () async {
                await context.push('/manage/members/new');
                ref.invalidate(membersPageProvider);
                ref.invalidate(ownerDashboardProvider);
              },
              backgroundColor: FnColors.lime,
              foregroundColor: FnColors.ink,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Add member'),
            )
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.sm),
          child: SearchField(
            hint: 'Search name, phone or member ID',
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 350),
                  () => setState(() => _q = v.trim()));
            },
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: FnSpace.lg),
            children: [
              for (final (value, label) in _filters)
                Padding(
                  padding: const EdgeInsets.only(right: FnSpace.sm),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _status == value,
                    onSelected: (_) => setState(() => _status = value),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(membersPageProvider(query).future),
            child: AsyncView<Json>(
              value: page,
              onRetry: () => ref.invalidate(membersPageProvider(query)),
              isEmpty: (d) => (d['items'] as List).isEmpty,
              empty: EmptyState(
                icon: Icons.people_outline,
                title: _q.isEmpty && _status == null
                    ? 'No members yet'
                    : 'No matching members',
                body: _q.isEmpty && _status == null
                    ? 'Members you register will appear here.'
                    : 'Try a different search or filter.',
              ),
              builder: (d) {
                final items = (d['items'] as List).cast<Json>();
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                      FnSpace.lg, FnSpace.sm, FnSpace.lg, 96),
                  itemCount: items.length + 1,
                  separatorBuilder: (_, __) =>
                      const SizedBox(height: FnSpace.sm),
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return Text(
                          '${d['total']} member${d['total'] == 1 ? '' : 's'}',
                          style: Theme.of(context).textTheme.bodySmall);
                    }
                    return MemberTile(member: items[i - 1]);
                  },
                );
              },
            ),
          ),
        ),
      ]),
    );
  }
}

class MemberTile extends StatelessWidget {
  const MemberTile(
      {super.key, required this.member, this.onTap, this.trailing});

  final Json member;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final end = member['membership_end_date'];
    return Card(
      child: InkWell(
        borderRadius: FnRadius.card,
        onTap: onTap ?? () => context.push('/manage/members/${member['id']}'),
        child: Padding(
          padding: const EdgeInsets.all(FnSpace.md),
          child: Row(children: [
            Avatar(member['full_name'] as String),
            const SizedBox(width: FnSpace.md),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(member['full_name'] as String,
                        style: t.titleSmall, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text('${member['member_code']} · ${member['phone']}',
                        style: t.bodySmall),
                  ]),
            ),
            trailing ??
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  StatusBadge(member['is_archived'] == true
                      ? 'archived'
                      : member['membership_status'] as String),
                  if (end != null) ...[
                    const SizedBox(height: 4),
                    Text('Ends ${dateLabel(end)}', style: t.bodySmall)
                  ],
                ]),
          ]),
        ),
      ),
    );
  }
}
