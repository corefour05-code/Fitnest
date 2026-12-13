import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../common/gym_providers.dart';
import '../payments/record_payment_sheet.dart';
import 'members_list_screen.dart';

final memberDetailProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) => ref.watch(apiProvider).get<Json>('/members/$id'),
);

class MemberDetailScreen extends ConsumerWidget {
  const MemberDetailScreen({super.key, required this.memberId});

  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(memberDetailProvider(memberId));
    final ws = ref.watch(workspaceProvider)!;
    void reload() {
      ref.invalidate(memberDetailProvider(memberId));
      ref.invalidate(membersPageProvider);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Member'),
        actions: [
          if (ws.can('members.edit') && detail.hasValue)
            PopupMenuButton<String>(
              onSelected: (v) async {
                final m = detail.value!['member'] as Json;
                if (v == 'edit') {
                  await context.push('/manage/members/$memberId/edit');
                  reload();
                } else {
                  final archive = v == 'archive';
                  final ok = !archive ||
                      await confirmAction(context,
                          title: 'Archive ${m['full_name']}?',
                          message: 'Their login is disabled and they are hidden from lists. History and payments are kept, and you can restore them later.',
                          confirmLabel: 'Archive',
                          destructive: true);
                  if (!ok || !context.mounted) return;
                  await runAction(context, () => ref.read(apiProvider).post<Json>('/members/$memberId/${archive ? 'archive' : 'restore'}'),
                      success: archive ? 'Member archived' : 'Member restored');
                  reload();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit details')),
                if (detail.value!['member']['is_archived'] == true)
                  const PopupMenuItem(value: 'restore', child: Text('Restore member'))
                else
                  const PopupMenuItem(value: 'archive', child: Text('Archive member')),
              ],
            ),
        ],
      ),
      body: AsyncView<Json>(
        value: detail,
        onRetry: reload,
        builder: (d) => RefreshIndicator(
          onRefresh: () => ref.refresh(memberDetailProvider(memberId).future),
          child: _MemberBody(data: d, ws: ws, onChanged: reload),
        ),
      ),
    );
  }
}

class _MemberBody extends ConsumerWidget {
  const _MemberBody({required this.data, required this.ws, required this.onChanged});

  final Json data;
  final ActiveWorkspace ws;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final m = data['member'] as Json;
    final memberships = (data['memberships'] as List).cast<Json>();
    final payments = (data['payments'] as List?)?.cast<Json>();
    final attendance = (data['attendance'] as List?)?.cast<Json>();
    final current = memberships.where((s) => ['active', 'frozen'].contains(s['effective_status'])).firstOrNull;
    final balance = data['balance_due'];
    final cur = ws.currency;
    final api = ref.read(apiProvider);

    return ListView(padding: const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl), children: [
      Row(children: [
        Avatar(m['full_name'] as String, size: 56),
        const SizedBox(width: FnSpace.lg),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m['full_name'] as String, style: t.headlineSmall),
            const SizedBox(height: 2),
            Text('${m['member_code']} · Joined ${dateLabel(m['joined_on'])}', style: t.bodySmall),
            const SizedBox(height: FnSpace.sm),
            StatusBadge(m['is_archived'] == true ? 'archived' : m['membership_status'] as String),
          ]),
        ),
      ]),
      const SizedBox(height: FnSpace.lg),
      Row(children: [
        if (ws.can('attendance.record'))
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.login, size: 18),
              label: const Text('Check in'),
              onPressed: () async {
                await runAction(context, () => api.post<Json>('/attendance/check-in', body: {'member_id': m['id']}),
                    success: '${m['full_name']} checked in');
                onChanged();
              },
            ),
          ),
        if (ws.can('attendance.record') && ws.can('payments.record')) const SizedBox(width: FnSpace.sm),
        if (ws.can('payments.record'))
          Expanded(
            child: FilledButton.icon(
              icon: const Icon(Icons.payments_outlined, size: 18),
              label: const Text('Payment'),
              onPressed: () async {
                final ok = await showRecordPaymentSheet(context,
                    memberId: m['id'] as String, memberName: m['full_name'] as String, memberships: memberships);
                if (ok == true) onChanged();
              },
            ),
          ),
      ]),

      // ---------------------------------------------------------------- membership
      SectionHeader('Membership',
          action: ws.can('memberships.manage') ? (current == null ? 'Add membership' : 'Renew') : null,
          onAction: () async {
        if (await showMembershipSheet(context, ref, memberId: m['id'] as String) == true) onChanged();
      }),
      if (current == null)
        const Card(child: EmptyState(icon: Icons.card_membership, title: 'No active membership'))
      else
        _CurrentMembership(sub: current, currency: cur, ws: ws, onChanged: onChanged),
      if (balance != null && toNum(balance) > 0)
        Padding(
          padding: const EdgeInsets.only(top: FnSpace.sm),
          child: Card(
            color: FnColors.warning.withValues(alpha: 0.07),
            child: ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined, color: FnColors.warning),
              title: Text('Outstanding ${money(balance, currency: cur)}'),
              subtitle: const Text('Across all memberships'),
            ),
          ),
        ),

      if (memberships.length > 1) ...[
        const SectionHeader('Membership history'),
        ListCard(children: [
          for (final s in memberships)
            ListTile(
              dense: true,
              title: Text('${s['plan_name']} · ${titleCase(s['kind'] as String)}'),
              subtitle: Text('${dateLabel(s['start_date'])} – ${dateLabel(s['end_date'])}'),
              trailing: StatusBadge(s['effective_status'] as String),
            ),
        ]),
      ],

      // ---------------------------------------------------------------- payments
      if (payments != null) ...[
        const SectionHeader('Payments'),
        if (payments.isEmpty)
          const Card(child: EmptyState(icon: Icons.receipt_long_outlined, title: 'No payments yet'))
        else
          ListCard(children: [
            for (final p in payments.take(10))
              ListTile(
                dense: true,
                title: Text(money(p['amount'], currency: cur),
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        decoration: p['status'] == 'reversed' ? TextDecoration.lineThrough : null)),
                subtitle: Text('${p['receipt_no']} · ${titleCase(p['method'] as String)} · ${dateLabel(p['paid_at'])}'),
                trailing: toNum(p['refunded_amount']) > 0
                    ? StatusBadge('pending', label: 'Refunded ${money(p['refunded_amount'], currency: cur)}')
                    : StatusBadge(p['status'] as String),
              ),
          ]),
      ],

      // ---------------------------------------------------------------- attendance & workout
      if (attendance != null) ...[
        const SectionHeader('Recent visits'),
        if (attendance.isEmpty)
          const Card(child: EmptyState(icon: Icons.event_available_outlined, title: 'No visits recorded'))
        else
          ListCard(children: [
            for (final a in attendance.take(5))
              ListTile(
                dense: true,
                title: Text(dateLabel(a['check_in_at'])),
                subtitle: Text('${timeLabel(a['check_in_at'])} – ${a['check_out_at'] == null ? 'in gym' : timeLabel(a['check_out_at'])}'),
                trailing: a['is_voided'] == true ? const StatusBadge('reversed', label: 'Voided') : null,
              ),
          ]),
      ],
      if (data['workout_plan'] != null) ...[
        const SectionHeader('Workout plan'),
        Card(
          child: ListTile(
            leading: const Icon(Icons.fitness_center),
            title: Text(data['workout_plan']['plan_name'] as String),
            subtitle: Text('Since ${dateLabel(data['workout_plan']['start_date'])}'),
          ),
        ),
      ],

      // ---------------------------------------------------------------- details
      const SectionHeader('Details'),
      ListCard(children: [
        KeyValueRow('Phone', m['phone'] as String),
        KeyValueRow('Email', (m['email'] as String?) ?? '—'),
        KeyValueRow('Gender', m['gender'] == null ? '—' : titleCase(m['gender'] as String)),
        KeyValueRow('Date of birth', dateLabel(m['date_of_birth'])),
        KeyValueRow('Address', (m['address'] as String?) ?? '—'),
        KeyValueRow('Emergency contact',
            m['emergency_contact_name'] == null ? '—' : '${m['emergency_contact_name']} · ${m['emergency_contact_phone'] ?? ''}'),
        KeyValueRow('App access', m['has_login'] == true ? 'Enabled' : 'Not enabled'),
      ]),
      if ((m['notes'] as String?)?.isNotEmpty ?? false) ...[
        const SectionHeader('Notes'),
        Card(child: Padding(padding: const EdgeInsets.all(FnSpace.lg), child: Text(m['notes'] as String))),
      ],
    ]);
  }
}

class _CurrentMembership extends ConsumerWidget {
  const _CurrentMembership({required this.sub, required this.currency, required this.ws, required this.onChanged});

  final Json sub;
  final String currency;
  final ActiveWorkspace ws;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final api = ref.read(apiProvider);
    final frozen = sub['effective_status'] == 'frozen';
    final end = parseDate(sub['end_date'])!;
    final daysLeft = end.difference(DateTime.now()).inDays + 1;
    final id = sub['id'];

    Future<void> withReason(String title, String action, String success, {bool destructive = false}) async {
      final reason = await promptText(context, title: title, label: 'Reason', destructive: destructive);
      if (reason == null || !context.mounted) return;
      await runAction(context, () => api.post<Json>('/memberships/$id/$action', body: {'reason': reason}), success: success);
      onChanged();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FnSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(sub['plan_name'] as String, style: t.titleLarge)),
            StatusBadge(sub['effective_status'] as String),
          ]),
          const SizedBox(height: FnSpace.xs),
          Text('${dateLabel(sub['start_date'])} – ${dateLabel(sub['end_date'])}', style: t.bodySmall),
          const SizedBox(height: FnSpace.lg),
          Row(children: [
            Expanded(child: _Metric(label: frozen ? 'Frozen since' : 'Days left', value: frozen ? dateLabel(sub['frozen_on']) : '${daysLeft < 0 ? 0 : daysLeft}')),
            Expanded(child: _Metric(label: 'Paid', value: money(sub['amount_paid'], currency: currency))),
            Expanded(child: _Metric(label: 'Balance', value: money(sub['balance_due'], currency: currency),
                tone: toNum(sub['balance_due']) > 0 ? FnColors.warning : null)),
          ]),
          if (ws.can('memberships.manage') || ws.can('memberships.extend')) ...[
            const SizedBox(height: FnSpace.lg),
            const Divider(),
            Wrap(spacing: FnSpace.xs, children: [
              if (ws.can('memberships.manage'))
                frozen
                    ? TextButton.icon(
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: const Text('Unfreeze'),
                        onPressed: () async {
                          await runAction(context, () => api.post<Json>('/memberships/$id/unfreeze'), success: 'Membership resumed');
                          onChanged();
                        })
                    : TextButton.icon(
                        icon: const Icon(Icons.ac_unit, size: 18),
                        label: const Text('Freeze'),
                        onPressed: () => withReason('Freeze membership', 'freeze', 'Membership frozen')),
              if (ws.can('memberships.extend'))
                TextButton.icon(
                  icon: const Icon(Icons.more_time, size: 18),
                  label: const Text('Extend'),
                  onPressed: () async {
                    final r = await showExtendDialog(context);
                    if (r == null || !context.mounted) return;
                    await runAction(context, () => api.post<Json>('/memberships/$id/extend', body: {'days': r.$1, 'reason': r.$2}),
                        success: 'Extended by ${r.$1} days');
                    onChanged();
                  },
                ),
              if (ws.can('memberships.manage'))
                TextButton.icon(
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('Change plan'),
                  onPressed: () async {
                    if (await showMembershipSheet(context, ref, memberId: sub['member_id'] as String, changeFrom: id as String) == true) {
                      onChanged();
                    }
                  },
                ),
              if (ws.can('memberships.manage'))
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: FnColors.danger),
                  icon: const Icon(Icons.block, size: 18),
                  label: const Text('Cancel'),
                  onPressed: () => withReason('Cancel membership', 'cancel', 'Membership cancelled', destructive: true),
                ),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, this.tone});

  final String label;
  final String value;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: t.bodySmall),
      const SizedBox(height: 2),
      Text(value, style: t.titleMedium?.copyWith(color: tone)),
    ]);
  }
}

/// New membership, renewal or plan change. Renewals start the day after the current one ends (server rule).
Future<bool?> showMembershipSheet(BuildContext context, WidgetRef ref, {required String memberId, String? changeFrom}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _MembershipSheet(memberId: memberId, changeFrom: changeFrom),
  );
}

class _MembershipSheet extends ConsumerStatefulWidget {
  const _MembershipSheet({required this.memberId, this.changeFrom});

  final String memberId;
  final String? changeFrom;

  @override
  ConsumerState<_MembershipSheet> createState() => _MembershipSheetState();
}

class _MembershipSheetState extends ConsumerState<_MembershipSheet> {
  String? _planId;
  final _discount = TextEditingController(text: '0');
  bool _busy = false;

  @override
  void dispose() {
    _discount.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_planId == null || Validators.amount(_discount.text, allowZero: true) != null) return;
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    final body = {'plan_id': _planId, 'discount': _discount.text.trim()};
    final r = await runAction(
      context,
      () => widget.changeFrom == null
          ? api.post<Json>('/members/${widget.memberId}/memberships', body: body)
          : api.post<Json>('/memberships/${widget.changeFrom}/change-plan', body: body),
      success: widget.changeFrom == null ? 'Membership added' : 'Plan changed',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final plans = ref.watch(activePlansProvider);
    final cur = ref.watch(workspaceProvider)?.currency ?? 'INR';
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(FnSpace.xl, 0, FnSpace.xl, FnSpace.xl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.changeFrom == null ? 'Add membership' : 'Change plan', style: t.titleLarge),
          if (widget.changeFrom != null)
            Text('The current membership ends today; payments stay on it. Apply any credit as a discount.', style: t.bodySmall),
          const SizedBox(height: FnSpace.lg),
          AsyncView<List<Json>>(
            value: plans,
            isEmpty: (l) => l.isEmpty,
            empty: const EmptyState(title: 'No active plans', body: 'Create a membership plan first.'),
            builder: (list) => Column(children: [
              for (final p in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: FnSpace.sm),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(FnRadius.md),
                    onTap: () => setState(() => _planId = p['id'] as String),
                    child: Container(
                      padding: const EdgeInsets.all(FnSpace.md),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(FnRadius.md),
                        border: Border.all(color: _planId == p['id'] ? FnColors.ink : FnColors.line, width: _planId == p['id'] ? 2 : 1),
                      ),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(p['name'] as String, style: t.titleSmall),
                            Text('${p['duration_days']} days', style: t.bodySmall),
                          ]),
                        ),
                        Text(money(p['price'], currency: cur), style: t.titleMedium),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: FnSpace.sm),
          TextFormField(
            controller: _discount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Discount'),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (v) => Validators.amount(v, allowZero: true),
          ),
          const SizedBox(height: FnSpace.xl),
          FilledButton(
            onPressed: _busy || _planId == null ? null : _submit,
            child: Text(_busy ? 'Saving…' : 'Confirm'),
          ),
        ]),
      ),
    );
  }
}

Future<String?> promptText(BuildContext context,
    {required String title, required String label, bool destructive = false}) async {
  final c = TextEditingController();
  final key = GlobalKey<FormState>();
  final r = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: Form(
        key: key,
        child: TextFormField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          validator: (v) => (v ?? '').trim().length < 2 ? 'Please add a short reason' : null,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Back')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: FnColors.danger) : null,
          onPressed: () {
            if (key.currentState!.validate()) Navigator.pop(d, c.text.trim());
          },
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
  c.dispose();
  return r;
}

Future<(int, String)?> showExtendDialog(BuildContext context) async {
  final days = TextEditingController(text: '7');
  final reason = TextEditingController();
  final key = GlobalKey<FormState>();
  final r = await showDialog<(int, String)>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Extend membership'),
      content: Form(
        key: key,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(
            controller: days,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Days'),
            validator: (v) {
              final n = int.tryParse(v ?? '');
              return n == null || n < 1 || n > 365 ? 'Enter 1–365 days' : null;
            },
          ),
          const SizedBox(height: FnSpace.md),
          TextFormField(
            controller: reason,
            decoration: const InputDecoration(labelText: 'Reason'),
            validator: (v) => (v ?? '').trim().length < 2 ? 'Required' : null,
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Back')),
        FilledButton(
          onPressed: () {
            if (key.currentState!.validate()) Navigator.pop(d, (int.parse(days.text), reason.text.trim()));
          },
          child: const Text('Extend'),
        ),
      ],
    ),
  );
  days.dispose();
  reason.dispose();
  return r;
}
