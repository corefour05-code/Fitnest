import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/utils/report_export.dart';
import '../../core/utils/whatsapp.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../common/member_picker.dart';
import '../members/member_detail_screen.dart';
import '../owner/owner_shell.dart';
import 'record_payment_sheet.dart';

/// Payment history filtered by method and a search (name, phone, member ID, receipt or reference).
final paymentsProvider = FutureProvider.autoDispose
    .family<Json, (String?, String)>((ref, f) => ref
        .watch(apiProvider)
        .get<Json>('/payments',
            query: {'method': f.$1, 'q': f.$2, 'page_size': 100}));

/// Outstanding balances, optionally searched by name, phone or member ID.
final outstandingProvider = FutureProvider.autoDispose
    .family<List<Json>, String>((ref, q) async => (await ref
            .watch(apiProvider)
            .get<List<dynamic>>('/payments/outstanding', query: {'q': q}))
        .cast<Json>());

/// Payments: history with reversal/refund, plus the outstanding-balances list.
/// Completed payments are never deleted — corrections are reversals or refunds with a reason.
class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  String? _method;
  String _q = '';
  String _oq = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(void Function(String) apply, String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350),
        () => setState(() => apply(v.trim())));
  }

  Future<void> _collect(
      String memberId, String memberName, String? subscriptionId) async {
    final d = await ref.read(apiProvider).get<Json>('/members/$memberId');
    if (!mounted) return;
    final ok = await showRecordPaymentSheet(context,
        memberId: memberId,
        memberName: memberName,
        memberships: (d['memberships'] as List).cast<Json>(),
        preselectSubscriptionId: subscriptionId);
    if (ok == true) {
      ref.invalidate(paymentsProvider);
      ref.invalidate(outstandingProvider);
      ref.invalidate(ownerDashboardProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Payments'),
          bottom: const TabBar(
              tabs: [Tab(text: 'History'), Tab(text: 'Outstanding')]),
        ),
        floatingActionButton: ws.can('payments.record') && ws.writeAllowed
            ? FloatingActionButton.extended(
                backgroundColor: FnColors.lime,
                foregroundColor: FnColors.ink,
                icon: const Icon(Icons.add),
                label: const Text('Record'),
                onPressed: () async {
                  final m = await pickMember(context, title: 'Payment from');
                  if (m == null || !context.mounted) return;
                  final d = await ref
                      .read(apiProvider)
                      .get<Json>('/members/${m['id']}');
                  if (!context.mounted) return;
                  final ok = await showRecordPaymentSheet(context,
                      memberId: m['id'] as String,
                      memberName: m['full_name'] as String,
                      memberships: (d['memberships'] as List).cast<Json>());
                  if (ok == true) {
                    ref.invalidate(paymentsProvider);
                    ref.invalidate(outstandingProvider);
                    ref.invalidate(ownerDashboardProvider);
                  }
                },
              )
            : null,
        body: TabBarView(children: [_history(ws), _outstanding(ws)]),
      ),
    );
  }

  Widget _history(ActiveWorkspace ws) {
    final page = ref.watch(paymentsProvider((_method, _q)));
    return Column(children: [
      Padding(
        padding:
            const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.md, FnSpace.lg, 0),
        child: SearchField(
            hint: 'Search name, phone, member ID or receipt',
            onChanged: (v) => _search((x) => _q = x, v)),
      ),
      SizedBox(
        height: 52,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding:
              const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.sm, FnSpace.lg, 0),
          children: [
            for (final (v, l) in [
              (null, 'All'),
              ...paymentMethods,
              ('online', 'Online')
            ])
              Padding(
                padding: const EdgeInsets.only(right: FnSpace.sm),
                child: ChoiceChip(
                    label: Text(l),
                    selected: _method == v,
                    onSelected: (_) => setState(() => _method = v)),
              ),
          ],
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(paymentsProvider((_method, _q)).future),
          child: AsyncView<Json>(
            value: page,
            onRetry: () => ref.invalidate(paymentsProvider((_method, _q))),
            isEmpty: (d) => (d['items'] as List).isEmpty,
            empty: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: _q.isEmpty
                    ? 'No payments recorded'
                    : 'No payments match "$_q"'),
            builder: (d) {
              final items = (d['items'] as List).cast<Json>();
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(
                    FnSpace.lg, FnSpace.md, FnSpace.lg, 96),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
                itemBuilder: (_, i) => _PaymentTile(
                    payment: items[i],
                    ws: ws,
                    onChanged: () {
                      ref.invalidate(paymentsProvider);
                      ref.invalidate(outstandingProvider);
                    }),
              );
            },
          ),
        ),
      ),
    ]);
  }

  Widget _outstanding(ActiveWorkspace ws) {
    final rows = ref.watch(outstandingProvider(_oq));
    final t = Theme.of(context).textTheme;
    final canCollect = ws.can('payments.record') && ws.writeAllowed;
    return Column(children: [
      Padding(
        padding:
            const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.md, FnSpace.lg, 0),
        child: SearchField(
            hint: 'Search name, phone or member ID',
            onChanged: (v) => _search((x) => _oq = x, v)),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(outstandingProvider(_oq).future),
          child: AsyncView<List<Json>>(
            value: rows,
            onRetry: () => ref.invalidate(outstandingProvider(_oq)),
            isEmpty: (l) => l.isEmpty,
            empty: EmptyState(
                icon: Icons.check_circle_outline,
                title: _oq.isEmpty
                    ? 'No outstanding balances'
                    : 'Nobody matching "$_oq" owes money'),
            builder: (list) {
              final total =
                  list.fold<num>(0, (a, r) => a + toNum(r['balance_due']));
              return ListView(
                  padding: const EdgeInsets.fromLTRB(
                      FnSpace.lg, FnSpace.md, FnSpace.lg, 96),
                  children: [
                    StatCard(
                        label: _oq.isEmpty
                            ? 'Total outstanding'
                            : 'Outstanding (filtered)',
                        value: money(total, currency: ws.currency),
                        caption: '${list.length} memberships',
                        icon: Icons.pending_actions_outlined,
                        accent: FnColors.warning),
                    const SizedBox(height: FnSpace.md),
                    for (final r in list)
                      Padding(
                        padding: const EdgeInsets.only(bottom: FnSpace.sm),
                        child: Card(
                          child: InkWell(
                            borderRadius: FnRadius.card,
                            onTap: () => context
                                .push('/manage/members/${r['member_id']}'),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(FnSpace.lg,
                                  FnSpace.md, FnSpace.md, FnSpace.md),
                              child: Row(children: [
                                Avatar(r['member_name'] as String),
                                const SizedBox(width: FnSpace.md),
                                Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(r['member_name'] as String,
                                            style: t.titleSmall),
                                        Text(
                                            '${r['member_code'] ?? ''} · ${r['member_phone']}',
                                            style: t.bodySmall),
                                        Text(
                                            '${r['plan_name']} · ends ${dateLabel(r['end_date'])}',
                                            style: t.bodySmall),
                                      ]),
                                ),
                                Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                          money(r['balance_due'],
                                              currency: ws.currency),
                                          style: t.titleSmall?.copyWith(
                                              color: FnColors.warning)),
                                      Row(mainAxisSize: MainAxisSize.min, children: [
                                        IconButton(
                                          tooltip: 'Remind on WhatsApp',
                                          visualDensity: VisualDensity.compact,
                                          icon: Icon(
                                            ws.hasFeature('whatsapp_share')
                                                ? Icons.chat_outlined
                                                : Icons.lock_outline,
                                            size: 18,
                                            color: FnColors.success,
                                          ),
                                          onPressed: () => openWhatsApp(
                                            context,
                                            ws: ws,
                                            phone: '${r['member_phone'] ?? ''}',
                                            message:
                                                WhatsAppTemplates.dueReminder(
                                              gymName: ws.gymName,
                                              memberName:
                                                  r['member_name'] as String,
                                              balance: money(r['balance_due'],
                                                  currency: ws.currency),
                                              planName:
                                                  r['plan_name'] as String?,
                                            ),
                                          ),
                                        ),
                                        if (canCollect)
                                          TextButton(
                                            style: TextButton.styleFrom(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                foregroundColor:
                                                    FnColors.success),
                                            onPressed: () => _collect(
                                                r['member_id'] as String,
                                                r['member_name'] as String,
                                                r['subscription_id'] as String?),
                                            child: const Text('Collect'),
                                          ),
                                      ]),
                                    ]),
                              ]),
                            ),
                          ),
                        ),
                      ),
                  ]);
            },
          ),
        ),
      ),
    ]);
  }
}

class _PaymentTile extends ConsumerWidget {
  const _PaymentTile(
      {required this.payment, required this.ws, required this.onChanged});

  final Json payment;
  final ActiveWorkspace ws;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final p = payment;
    final reversed = p['status'] == 'reversed';
    final refunded = toNum(p['refunded_amount']);
    final canAct = ws.can('payments.refund') &&
        ws.writeAllowed &&
        p['status'] == 'completed';
    return Card(
      child: InkWell(
        borderRadius: FnRadius.card,
        onTap: () => context.push('/manage/members/${p['member_id']}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              FnSpace.lg, FnSpace.md, FnSpace.xs, FnSpace.md),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p['member_name'] as String, style: t.titleSmall),
                    if (p['member_code'] != null)
                      Text('${p['member_code']} · ${p['member_phone'] ?? ''}',
                          style: t.bodySmall),
                    const SizedBox(height: 2),
                    Text(
                        '${p['receipt_no'] ?? '—'} · ${titleCase(p['method'] as String)} · ${dateTimeLabel(p['paid_at'])}',
                        style: t.bodySmall),
                    if (refunded > 0)
                      Text('Refunded ${money(refunded, currency: ws.currency)}',
                          style:
                              t.bodySmall?.copyWith(color: FnColors.warning)),
                    if (reversed && p['reversal_reason'] != null)
                      Text('Reversed: ${p['reversal_reason']}',
                          style: t.bodySmall?.copyWith(color: FnColors.danger)),
                  ]),
            ),
            Text(money(p['amount'], currency: ws.currency),
                style: t.titleMedium?.copyWith(
                    decoration: reversed ? TextDecoration.lineThrough : null)),
            if (!reversed && (p['member_phone'] as String?)?.isNotEmpty == true)
              IconButton(
                tooltip: 'Share receipt / WhatsApp',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  ws.hasFeature('whatsapp_share')
                      ? Icons.share_outlined
                      : Icons.lock_outline,
                  size: 18,
                  color: FnColors.success,
                ),
                onPressed: () async {
                  if (!ws.hasFeature('whatsapp_share')) {
                    openWhatsApp(
                        context, ws: ws, phone: '${p['member_phone']}', message: '');
                    return;
                  }
                  final choice = await showModalBottomSheet<String>(
                    context: context,
                    builder: (c) => SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListTile(
                            leading: const Icon(Icons.picture_as_pdf_outlined,
                                color: FnColors.danger),
                            title: const Text('Share Receipt PDF'),
                            subtitle: const Text(
                                'Send invoice PDF via WhatsApp, email, or print'),
                            onTap: () => Navigator.pop(c, 'pdf'),
                          ),
                          ListTile(
                            leading: const Icon(Icons.chat_outlined,
                                color: FnColors.success),
                            title: const Text('Send Text on WhatsApp'),
                            subtitle:
                                const Text('Opens chat with receipt summary'),
                            onTap: () => Navigator.pop(c, 'wa'),
                          ),
                        ],
                      ),
                    ),
                  );
                  if (!context.mounted) return;
                  if (choice == 'pdf') {
                    await sharePaymentReceiptPdf(
                      gymName: ws.gymName,
                      memberName: p['member_name'] as String,
                      memberCode: p['member_code'] as String?,
                      memberPhone: p['member_phone'] as String?,
                      amount: '${p['amount']}',
                      method: titleCase(p['method'] as String),
                      receiptNo: '${p['receipt_no'] ?? '-'}',
                      paidAtLabel: dateTimeLabel(p['paid_at']),
                      reference: p['reference'] as String?,
                      currency: ws.currency,
                    );
                  } else if (choice == 'wa') {
                    await openWhatsApp(
                      context,
                      ws: ws,
                      phone: p['member_phone'] as String,
                      message: WhatsAppTemplates.receipt(
                        gymName: ws.gymName,
                        memberName: p['member_name'] as String,
                        amount: money(p['amount'], currency: ws.currency),
                        method: titleCase(p['method'] as String),
                        receiptNo: '${p['receipt_no'] ?? '-'}',
                      ),
                    );
                  }
                },
              ),
            if (canAct)
              PopupMenuButton<String>(
                onSelected: (v) async {
                  final api = ref.read(apiProvider);
                  if (v == 'reverse') {
                    final reason = await promptText(context,
                        title: 'Reverse payment',
                        label: 'Reason',
                        destructive: true);
                    if (reason == null || !context.mounted) return;
                    await runAction(
                        context,
                        () => api.post<Json>('/payments/${p['id']}/reverse',
                            body: {'reason': reason}),
                        success: 'Payment reversed');
                  } else {
                    final r = await _refundDialog(
                        context, toNum(p['amount']) - refunded);
                    if (r == null || !context.mounted) return;
                    await runAction(
                        context,
                        () => api.post<Json>('/payments/${p['id']}/refunds',
                            body: r),
                        success: 'Refund recorded');
                  }
                  onChanged();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'refund', child: Text('Record refund')),
                  if (refunded == 0)
                    const PopupMenuItem(
                        value: 'reverse',
                        child: Text('Reverse (entered in error)')),
                ],
              )
            else
              const SizedBox(width: FnSpace.md),
          ]),
        ),
      ),
    );
  }
}

Future<Json?> _refundDialog(BuildContext context, num max) async {
  final amount = TextEditingController(text: max.toStringAsFixed(2));
  final reason = TextEditingController();
  final reference = TextEditingController();
  String method = 'cash';
  final key = GlobalKey<FormState>();
  final r = await showDialog<Json>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: const Text('Record refund'),
        content: Form(
          key: key,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: 'Amount',
                    helperText: 'Up to ${max.toStringAsFixed(2)}'),
                validator: (v) =>
                    Validators.amount(v) ??
                    (toNum(v) > max ? 'Exceeds refundable amount' : null),
              ),
              const SizedBox(height: FnSpace.md),
              DropdownButtonFormField<String>(
                value: method,
                decoration: const InputDecoration(labelText: 'Refunded via'),
                items: [
                  for (final (v, l) in paymentMethods)
                    DropdownMenuItem(value: v, child: Text(l))
                ],
                onChanged: (v) => set(() => method = v!),
              ),
              const SizedBox(height: FnSpace.md),
              TextFormField(
                  controller: reference,
                  decoration:
                      const InputDecoration(labelText: 'Reference (optional)')),
              const SizedBox(height: FnSpace.md),
              TextFormField(
                controller: reason,
                decoration: const InputDecoration(labelText: 'Reason'),
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'Required' : null,
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Back')),
          FilledButton(
            onPressed: () {
              if (!key.currentState!.validate()) return;
              Navigator.pop(d, <String, dynamic>{
                'amount': amount.text.trim(),
                'method': method,
                'reason': reason.text.trim(),
                'reference': reference.text.trim().isEmpty
                    ? null
                    : reference.text.trim(),
              });
            },
            child: const Text('Record refund'),
          ),
        ],
      ),
    ),
  );
  amount.dispose();
  reason.dispose();
  reference.dispose();
  return r;
}
