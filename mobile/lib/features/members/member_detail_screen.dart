import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/utils/whatsapp.dart';
import '../../core/widgets/widgets.dart';
import '../attendance/face_kiosk_screen.dart';
import '../authentication/session.dart';
import '../common/gym_providers.dart';
import '../payments/record_payment_sheet.dart';
import '../staff/staff_management_screen.dart' show showResetPasswordDialog;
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
          if ((ws.can('members.edit') || ws.can('members.reset_password')) &&
              detail.hasValue)
            PopupMenuButton<String>(
              onSelected: (v) async {
                final m = detail.value!['member'] as Json;
                if (v == 'edit') {
                  await context.push('/manage/members/$memberId/edit');
                  reload();
                } else if (v == 'reset_password') {
                  await showResetPasswordDialog(
                    context,
                    ref,
                    endpoint: '/members/$memberId/reset-password',
                    personName: '${m['full_name']}',
                    loginHint: '${m['phone'] ?? m['email'] ?? ''}',
                  );
                } else {
                  final archive = v == 'archive';
                  final ok = !archive ||
                      await confirmAction(context,
                          title: 'Archive ${m['full_name']}?',
                          message:
                              'Their login is disabled and they are hidden from lists. History and payments are kept, and you can restore them later.',
                          confirmLabel: 'Archive',
                          destructive: true);
                  if (!ok || !context.mounted) return;
                  await runAction(
                      context,
                      () => ref.read(apiProvider).post<Json>(
                          '/members/$memberId/${archive ? 'archive' : 'restore'}'),
                      success: archive ? 'Member archived' : 'Member restored');
                  reload();
                }
              },
              itemBuilder: (_) => [
                if (ws.can('members.edit'))
                  const PopupMenuItem(
                      value: 'edit', child: Text('Edit details')),
                if (ws.can('members.reset_password') &&
                    detail.value!['member']['has_login'] == true)
                  const PopupMenuItem(
                      value: 'reset_password',
                      child: Text('Reset app password')),
                if (ws.can('members.edit')) ...[
                  if (detail.value!['member']['is_archived'] == true)
                    const PopupMenuItem(
                        value: 'restore', child: Text('Restore member'))
                  else
                    const PopupMenuItem(
                        value: 'archive', child: Text('Archive member')),
                ],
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
  const _MemberBody(
      {required this.data, required this.ws, required this.onChanged});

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
    final current = memberships
        .where((s) => ['active', 'frozen'].contains(s['effective_status']))
        .firstOrNull;
    final balance = data['balance_due'];
    final cur = ws.currency;
    final api = ref.read(apiProvider);

    return ListView(
        padding: const EdgeInsets.fromLTRB(
            FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl),
        children: [
          Row(children: [
            Avatar(m['full_name'] as String, size: 56),
            const SizedBox(width: FnSpace.lg),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m['full_name'] as String, style: t.headlineSmall),
                    const SizedBox(height: 2),
                    Text(
                        '${m['member_code']} · Joined ${dateLabel(m['joined_on'])}',
                        style: t.bodySmall),
                    const SizedBox(height: FnSpace.sm),
                    Row(children: [
                      StatusBadge(m['is_archived'] == true
                          ? 'archived'
                          : m['membership_status'] as String),
                      if (data['is_personal_training'] == true) ...[
                        const SizedBox(width: 6),
                        const _PtTag()
                      ],
                    ]),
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
                    await runAction(
                        context,
                        () => api.post<Json>('/attendance/check-in',
                            body: {'member_id': m['id']}),
                        success: '${m['full_name']} checked in');
                    onChanged();
                  },
                ),
              ),
            if (ws.can('attendance.record') && ws.can('payments.record'))
              const SizedBox(width: FnSpace.sm),
            if (ws.can('payments.record'))
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: const Text('Collect payment'),
                  onPressed: () async {
                    final ok = await showRecordPaymentSheet(context,
                        memberId: m['id'] as String,
                        memberName: m['full_name'] as String,
                        memberships: memberships);
                    if (ok == true) onChanged();
                  },
                ),
              ),
          ]),

          const SizedBox(height: FnSpace.sm),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: Icon(
                  ws.hasFeature('whatsapp_share')
                      ? Icons.chat_outlined
                      : Icons.lock_outline,
                  size: 18,
                ),
                label: const Text('WhatsApp'),
                onPressed: () {
                  final phone = (m['phone'] as String?) ?? '';
                  final due = toNum(balance);
                  final msg = due > 0
                      ? WhatsAppTemplates.dueReminder(
                          gymName: ws.gymName,
                          memberName: m['full_name'] as String,
                          balance: money(due, currency: cur),
                          planName: current?['plan_name'] as String?,
                        )
                      : current != null
                          ? WhatsAppTemplates.expiryReminder(
                              gymName: ws.gymName,
                              memberName: m['full_name'] as String,
                              planName: current['plan_name'] as String,
                              endDate: dateLabel(current['end_date']),
                            )
                          : WhatsAppTemplates.welcome(
                              gymName: ws.gymName,
                              memberName: m['full_name'] as String,
                              memberCode: m['member_code'] as String?,
                            );
                  openWhatsApp(context, ws: ws, phone: phone, message: msg);
                },
              ),
            ),
            if (ws.can('attendance.face_enroll') && ws.writeAllowed) ...[
              const SizedBox(width: FnSpace.sm),
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(
                    !ws.hasFeature('face_attendance')
                        ? Icons.lock_outline
                        : (data['face_enrolled'] == true
                            ? Icons.verified_user_outlined
                            : Icons.face_retouching_natural),
                    size: 18,
                  ),
                  label: Text(data['face_enrolled'] == true
                      ? 'Face saved'
                      : 'Add face'),
                  onPressed: () async {
                    if (!ws.hasFeature('face_attendance')) {
                      showModalBottomSheet<void>(
                        context: context,
                        builder: (_) => const SizedBox(
                          height: 360,
                          child: LockedFeature(
                              title: 'Face recognition kiosk',
                              planNeeded: 'Premium'),
                        ),
                      );
                      return;
                    }
                    if (data['face_enrolled'] == true) {
                      final action = await showModalBottomSheet<String>(
                        context: context,
                        builder: (c) => SafeArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListTile(
                                leading: const Icon(Icons.refresh),
                                title: const Text('Re-register face'),
                                onTap: () => Navigator.pop(c, 'update'),
                              ),
                              ListTile(
                                leading: const Icon(Icons.delete_outline,
                                    color: FnColors.danger),
                                title: const Text('Delete face data',
                                    style: TextStyle(color: FnColors.danger)),
                                onTap: () => Navigator.pop(c, 'delete'),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (!context.mounted) return;
                      if (action == 'delete') {
                        await runAction(
                          context,
                          () => api.delete('/attendance/face/${m['id']}'),
                          success: 'Face data deleted',
                        );
                        onChanged();
                        return;
                      } else if (action != 'update') {
                        return;
                      }
                    }
                    final ok = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FaceEnrollScreen(
                          memberId: m['id'] as String,
                          memberName: m['full_name'] as String,
                        ),
                      ),
                    );
                    if (ok == true) onChanged();
                  },
                ),
              ),
            ],
          ]),

          if (m['trainer_id'] == ws.id) ...[
            const SizedBox(height: FnSpace.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.fitness_center, size: 18),
                label: Text(data['is_personal_training'] == true
                    ? 'PT: send today\'s workout'
                    : 'Send a workout'),
                onPressed: () => context.push('/trainer/clients/${m['id']}'),
              ),
            ),
          ],

          // ---------------------------------------------------------------- membership
          SectionHeader('Membership',
              action: ws.can('memberships.manage')
                  ? (current == null ? 'Add membership' : 'Renew / add months')
                  : null, onAction: () async {
            if (await showMembershipSheet(context, ref,
                    memberId: m['id'] as String) ==
                true) onChanged();
          }),
          if (current == null)
            const Card(
                child: EmptyState(
                    icon: Icons.card_membership, title: 'No active membership'))
          else
            _CurrentMembership(
                sub: current, currency: cur, ws: ws, onChanged: onChanged),
          if (balance != null && toNum(balance) > 0)
            Padding(
              padding: const EdgeInsets.only(top: FnSpace.sm),
              child: Card(
                color: FnColors.warning.withValues(alpha: 0.07),
                child: ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined,
                      color: FnColors.warning),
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
                  title: Text(
                      '${s['plan_name']} · ${titleCase(s['kind'] as String)}'),
                  subtitle: Text(
                      '${dateLabel(s['start_date'])} – ${dateLabel(s['end_date'])}'),
                  trailing: StatusBadge(s['effective_status'] as String),
                ),
            ]),
          ],

          // ---------------------------------------------------------------- payments
          if (payments != null) ...[
            const SectionHeader('Payments'),
            if (payments.isEmpty)
              const Card(
                  child: EmptyState(
                      icon: Icons.receipt_long_outlined,
                      title: 'No payments yet'))
            else
              ListCard(children: [
                for (final p in payments.take(10))
                  ListTile(
                    dense: true,
                    title: Text(money(p['amount'], currency: cur),
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            decoration: p['status'] == 'reversed'
                                ? TextDecoration.lineThrough
                                : null)),
                    subtitle: Text(
                        '${p['receipt_no']} · ${titleCase(p['method'] as String)} · ${dateLabel(p['paid_at'])}'),
                    trailing: toNum(p['refunded_amount']) > 0
                        ? StatusBadge('pending',
                            label:
                                'Refunded ${money(p['refunded_amount'], currency: cur)}')
                        : StatusBadge(p['status'] as String),
                  ),
              ]),
          ],

          // ---------------------------------------------------------------- attendance & workout
          if (attendance != null) ...[
            const SectionHeader('Recent visits'),
            if (attendance.isEmpty)
              const Card(
                  child: EmptyState(
                      icon: Icons.event_available_outlined,
                      title: 'No visits recorded'))
            else
              ListCard(children: [
                for (final a in attendance.take(5))
                  ListTile(
                    dense: true,
                    title: Text(dateLabel(a['check_in_at'])),
                    subtitle: Text(
                        '${timeLabel(a['check_in_at'])} – ${a['check_out_at'] == null ? 'in gym' : timeLabel(a['check_out_at'])}'),
                    trailing: a['is_voided'] == true
                        ? const StatusBadge('reversed', label: 'Voided')
                        : null,
                  ),
              ]),
          ],
          if (data['workout_plan'] != null) ...[
            const SectionHeader('Workout plan'),
            Card(
              child: ListTile(
                leading: const Icon(Icons.fitness_center),
                title: Text(data['workout_plan']['plan_name'] as String),
                subtitle: Text(
                    'Since ${dateLabel(data['workout_plan']['start_date'])}'),
              ),
            ),
          ],

          // ---------------------------------------------------------------- details
          const SectionHeader('Details'),
          ListCard(children: [
            KeyValueRow('Phone', m['phone'] as String),
            KeyValueRow('Email', (m['email'] as String?) ?? '—'),
            KeyValueRow('Gender',
                m['gender'] == null ? '—' : titleCase(m['gender'] as String)),
            KeyValueRow('Date of birth', dateLabel(m['date_of_birth'])),
            KeyValueRow('Address', (m['address'] as String?) ?? '—'),
            KeyValueRow(
                'Emergency contact',
                m['emergency_contact_name'] == null
                    ? '—'
                    : '${m['emergency_contact_name']} · ${m['emergency_contact_phone'] ?? ''}'),
            KeyValueRow(
                'Trainer',
                data['trainer'] == null
                    ? 'Not assigned'
                    : '${data['trainer']['name']}'),
            KeyValueRow('App access',
                m['has_login'] == true ? 'Enabled' : 'Not enabled'),
          ]),
          if ((m['notes'] as String?)?.isNotEmpty ?? false) ...[
            const SectionHeader('Notes'),
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(FnSpace.lg),
                    child: Text(m['notes'] as String))),
          ],
        ]);
  }
}

class _CurrentMembership extends ConsumerWidget {
  const _CurrentMembership(
      {required this.sub,
      required this.currency,
      required this.ws,
      required this.onChanged});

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

    Future<void> withReason(String title, String action, String success,
        {bool destructive = false}) async {
      final reason = await promptText(context,
          title: title, label: 'Reason', destructive: destructive);
      if (reason == null || !context.mounted) return;
      await runAction(
          context,
          () => api
              .post<Json>('/memberships/$id/$action', body: {'reason': reason}),
          success: success);
      onChanged();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FnSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(sub['plan_name'] as String, style: t.titleLarge)),
            StatusBadge(sub['effective_status'] as String),
          ]),
          const SizedBox(height: FnSpace.xs),
          Text(
              '${dateLabel(sub['start_date'])} – ${dateLabel(sub['end_date'])}',
              style: t.bodySmall),
          const SizedBox(height: FnSpace.lg),
          Row(children: [
            Expanded(
                child: _Metric(
                    label: frozen ? 'Frozen since' : 'Days left',
                    value: frozen
                        ? dateLabel(sub['frozen_on'])
                        : '${daysLeft < 0 ? 0 : daysLeft}')),
            Expanded(
                child: _Metric(
                    label: 'Paid',
                    value: money(sub['amount_paid'], currency: currency))),
            Expanded(
                child: _Metric(
                    label: 'Balance',
                    value: money(sub['balance_due'], currency: currency),
                    tone: toNum(sub['balance_due']) > 0
                        ? FnColors.warning
                        : null)),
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
                          await runAction(context,
                              () => api.post<Json>('/memberships/$id/unfreeze'),
                              success: 'Membership resumed');
                          onChanged();
                        })
                    : TextButton.icon(
                        icon: const Icon(Icons.ac_unit, size: 18),
                        label: const Text('Freeze'),
                        onPressed: () => withReason('Freeze membership',
                            'freeze', 'Membership frozen')),
              if (ws.can('memberships.extend'))
                TextButton.icon(
                  icon: const Icon(Icons.more_time, size: 18),
                  label: const Text('Add free days'),
                  onPressed: () async {
                    final r = await showExtendDialog(context);
                    if (r == null || !context.mounted) return;
                    await runAction(
                        context,
                        () => api.post<Json>('/memberships/$id/extend',
                            body: {'days': r.$1, 'reason': r.$2}),
                        success: 'Extended by ${r.$1} days');
                    onChanged();
                  },
                ),
              if (ws.can('memberships.manage'))
                TextButton.icon(
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('Change plan now'),
                  onPressed: () async {
                    if (await showMembershipSheet(context, ref,
                            memberId: sub['member_id'] as String,
                            changeFrom: id as String) ==
                        true) {
                      onChanged();
                    }
                  },
                ),
              if (ws.can('memberships.manage'))
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: FnColors.danger),
                  icon: const Icon(Icons.block, size: 18),
                  label: const Text('Cancel'),
                  onPressed: () => withReason(
                      'Cancel membership', 'cancel', 'Membership cancelled',
                      destructive: true),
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

/// New membership, renewal ("extend for more months") or an immediate plan change, with an optional
/// payment in the same step. Renewals start the day after the current membership ends (server rule);
/// the preview shows the exact dates before anything is saved.
Future<bool?> showMembershipSheet(BuildContext context, WidgetRef ref,
    {required String memberId, String? changeFrom}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) =>
        _MembershipSheet(memberId: memberId, changeFrom: changeFrom),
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
  Json? _preview;
  bool _loadingPreview = false;
  final _discount = TextEditingController(text: '0');
  final _pay = TextEditingController();
  final _ref = TextEditingController();
  String _method = 'cash';
  bool _collect = true;
  bool _busy = false;

  bool get _isChange => widget.changeFrom != null;

  @override
  void dispose() {
    _discount.dispose();
    _pay.dispose();
    _ref.dispose();
    super.dispose();
  }

  num get _price => toNum(_preview?['price']);
  num get _discountValue => num.tryParse(_discount.text.trim()) ?? 0;
  num get _total => (_price - _discountValue).clamp(0, double.infinity);

  Future<void> _selectPlan(String id) async {
    setState(() {
      _planId = id;
      _preview = null;
      _loadingPreview = true;
    });
    try {
      final p = await ref
          .read(apiProvider)
          .get<Json>('/members/${widget.memberId}/memberships/preview', query: {
        'plan_id': id,
        if (_isChange) 'change_from': widget.changeFrom
      });
      if (!mounted || _planId != id) return;
      setState(() {
        _preview = p;
        _discount.text =
            _isChange ? '${toNum(p['suggested_credit']).toInt()}' : '0';
        _pay.text = _fmt(_total);
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _loadingPreview = false);
    }
  }

  static String _fmt(num v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  String? _validate() {
    if (_planId == null || _preview == null) return 'Choose a plan';
    if (_preview!['blocked_reason'] != null)
      return _preview!['blocked_reason'] as String;
    if (Validators.amount(_discount.text, allowZero: true) != null)
      return 'Check the discount';
    if (_discountValue > _price)
      return 'Discount cannot be more than the plan price';
    if (_collect) {
      final a = num.tryParse(_pay.text.trim());
      if (a == null || a < 0) return 'Enter the amount paid now';
      if (a > _total) return 'Amount paid cannot be more than ${_fmt(_total)}';
      if (a > 0 && _method != 'cash' && _ref.text.trim().isEmpty)
        return 'Add the UPI / card / bank reference';
    }
    return null;
  }

  Future<void> _submit() async {
    final err = _validate();
    if (err != null) {
      showError(context, ApiException(err));
      return;
    }
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    final amount = _collect ? num.parse(_pay.text.trim()) : 0;
    final body = {
      'plan_id': _planId,
      'discount': _discount.text.trim(),
      if (amount > 0) ...{
        'payment_amount': _fmt(amount),
        'payment_method': _method,
        if (_ref.text.trim().isNotEmpty) 'payment_reference': _ref.text.trim(),
      },
    };
    final r = await runAction(
      context,
      () => _isChange
          ? api.post<Json>('/memberships/${widget.changeFrom}/change-plan',
              body: body)
          : api.post<Json>('/members/${widget.memberId}/memberships',
              body: body),
      success: _isChange ? 'Plan changed' : 'Membership saved',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final plans = ref.watch(activePlansProvider);
    final ws = ref.watch(workspaceProvider);
    final cur = ws?.currency ?? 'INR';
    final canPay = ws?.can('payments.record') ?? false;
    final t = Theme.of(context).textTheme;
    final pv = _preview;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding:
            const EdgeInsets.fromLTRB(FnSpace.xl, 0, FnSpace.xl, FnSpace.xl),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_isChange ? 'Change plan now' : 'Renew or add membership',
              style: t.titleLarge),
          const SizedBox(height: 2),
          Text(
              _isChange
                  ? 'The current plan stops today and the new one starts today. Unused days become a credit.'
                  : 'If a plan is running, the new one starts the day after it ends. No days are lost.',
              style: t.bodySmall),
          const SizedBox(height: FnSpace.lg),
          Text('1. Choose a plan', style: t.labelSmall),
          const SizedBox(height: FnSpace.sm),
          AsyncView<List<Json>>(
            value: plans,
            isEmpty: (l) => l.isEmpty,
            empty: const EmptyState(
                title: 'No active plans',
                body: 'Create a membership plan first.'),
            builder: (list) => Column(children: [
              for (final p in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: FnSpace.sm),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(FnRadius.md),
                    onTap: _busy ? null : () => _selectPlan(p['id'] as String),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.all(FnSpace.md),
                      decoration: BoxDecoration(
                        color: _planId == p['id'] ? FnColors.lime50 : null,
                        borderRadius: BorderRadius.circular(FnRadius.md),
                        border: Border.all(
                            color: _planId == p['id']
                                ? FnColors.ink
                                : FnColors.line,
                            width: _planId == p['id'] ? 2 : 1),
                      ),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Flexible(
                                      child: Text(p['name'] as String,
                                          style: t.titleSmall)),
                                  if (p['is_personal_training'] == true) ...[
                                    const SizedBox(width: 6),
                                    const _PtTag(),
                                  ],
                                ]),
                                Text('${p['duration_days']} days',
                                    style: t.bodySmall),
                              ]),
                        ),
                        Text(money(p['price'], currency: cur),
                            style: t.titleMedium),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
          if (_loadingPreview)
            const Padding(
                padding: EdgeInsets.all(FnSpace.md),
                child: LinearProgressIndicator()),
          if (pv != null) ...[
            const SizedBox(height: FnSpace.sm),
            Container(
              padding: const EdgeInsets.all(FnSpace.md),
              decoration: BoxDecoration(
                  color: FnColors.ink,
                  borderRadius: BorderRadius.circular(FnRadius.md)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.event_available,
                          color: FnColors.lime, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                            '${dateLabel(pv['start_date'])}  →  ${dateLabel(pv['end_date'])}',
                            style: const TextStyle(
                                color: FnColors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 15)),
                      ),
                    ]),
                    const SizedBox(height: 4),
                    Text(
                      _isChange
                          ? '${pv['current_plan']} stops today (was until ${dateLabel(pv['current_end_date'])}).'
                          : (pv['current_end_date'] == null
                              ? 'Starts today.'
                              : 'Starts right after the current plan ends on ${dateLabel(pv['current_end_date'])}.'),
                      style: const TextStyle(
                          color: Color(0xB3FFFFFF), fontSize: 12.5),
                    ),
                    if (_isChange && toNum(pv['unpaid_on_current']) > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                          'Note: ${money(pv['unpaid_on_current'], currency: cur)} still unpaid on the current plan will '
                          'no longer be due.',
                          style: const TextStyle(
                              color: Color(0xFFF7C948), fontSize: 12.5)),
                    ],
                  ]),
            ),
            if (pv['blocked_reason'] != null) ...[
              const SizedBox(height: FnSpace.sm),
              Text(pv['blocked_reason'] as String,
                  style: t.bodySmall?.copyWith(color: FnColors.danger)),
            ],
            const SizedBox(height: FnSpace.lg),
            Text(_isChange ? '2. Credit and discount' : '2. Discount',
                style: t.labelSmall),
            const SizedBox(height: FnSpace.sm),
            TextFormField(
              controller: _discount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _isChange ? 'Credit / discount' : 'Discount',
                helperText: _isChange
                    ? 'Suggested: ${money(pv['suggested_credit'], currency: cur)} for unused days already paid'
                    : null,
              ),
              onChanged: (_) => setState(() => _pay.text = _fmt(_total)),
            ),
            const SizedBox(height: FnSpace.lg),
            Row(children: [
              Expanded(child: Text('3. Payment now', style: t.labelSmall)),
              if (canPay)
                Switch(
                    value: _collect,
                    onChanged: (v) => setState(() => _collect = v)),
            ]),
            if (!canPay)
              Text('You can record the payment later from Payments.',
                  style: t.bodySmall)
            else if (_collect) ...[
              TextFormField(
                controller: _pay,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: 'Amount paid now',
                    prefixText: '${currencySymbol(cur)} '),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: FnSpace.sm),
              Wrap(spacing: FnSpace.sm, children: [
                for (final m in const ['cash', 'upi', 'card', 'bank_transfer'])
                  ChoiceChip(
                    label: Text(m == 'upi' ? 'UPI' : titleCase(m)),
                    selected: _method == m,
                    onSelected: (_) => setState(() => _method = m),
                  ),
              ]),
              if (_method != 'cash') ...[
                const SizedBox(height: FnSpace.sm),
                TextFormField(
                    controller: _ref,
                    decoration: const InputDecoration(
                        labelText: 'Transaction reference')),
              ],
            ] else
              Text(
                  'The full amount will show in Outstanding until it is collected.',
                  style: t.bodySmall),
            const SizedBox(height: FnSpace.lg),
            _SummaryRow('Plan price', money(_price, currency: cur)),
            if (_discountValue > 0)
              _SummaryRow(_isChange ? 'Credit / discount' : 'Discount',
                  '− ${money(_discountValue, currency: cur)}'),
            _SummaryRow('Total', money(_total, currency: cur), bold: true),
            if (canPay && _collect)
              _SummaryRow('Paying now',
                  money(num.tryParse(_pay.text) ?? 0, currency: cur)),
            _SummaryRow(
                'Balance after this',
                money(
                    (_total -
                            (canPay && _collect
                                ? (num.tryParse(_pay.text) ?? 0)
                                : 0))
                        .clamp(0, double.infinity),
                    currency: cur),
                bold: true),
          ],
          const SizedBox(height: FnSpace.xl),
          FilledButton(
            onPressed: _busy || pv == null || pv['blocked_reason'] != null
                ? null
                : _submit,
            child: Text(_busy
                ? 'Saving…'
                : (_isChange ? 'Change plan' : 'Save membership')),
          ),
        ]),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        fontSize: bold ? 15 : 13.5);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(label, style: style)),
        Text(value, style: style)
      ]),
    );
  }
}

class _PtTag extends StatelessWidget {
  const _PtTag();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
            color: FnColors.ink, borderRadius: BorderRadius.circular(6)),
        child: const Text('PT',
            style: TextStyle(
                color: FnColors.lime,
                fontSize: 10,
                fontWeight: FontWeight.w800)),
      );
}

Future<String?> promptText(BuildContext context,
    {required String title,
    required String label,
    bool destructive = false}) async {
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
          validator: (v) =>
              (v ?? '').trim().length < 2 ? 'Please add a short reason' : null,
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(d), child: const Text('Back')),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: FnColors.danger)
              : null,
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
        TextButton(
            onPressed: () => Navigator.pop(d), child: const Text('Back')),
        FilledButton(
          onPressed: () {
            if (key.currentState!.validate())
              Navigator.pop(d, (int.parse(days.text), reason.text.trim()));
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
