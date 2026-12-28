import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';

const paymentMethods = <(String, String)>[
  ('cash', 'Cash'),
  ('upi', 'UPI'),
  ('card', 'Card'),
  ('bank_transfer', 'Bank transfer'),
];

/// Records a manual payment (cash/UPI/card/transfer). Online payments are never marked paid
/// from the app — they are confirmed only by the gateway's verified webhook.
Future<bool?> showRecordPaymentSheet(
  BuildContext context, {
  required String memberId,
  required String memberName,
  List<Json> memberships = const [],
  String? preselectSubscriptionId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RecordPaymentSheet(
      memberId: memberId,
      memberName: memberName,
      memberships:
          memberships.where((m) => toNum(m['balance_due']) > 0).toList(),
      preselect: preselectSubscriptionId,
    ),
  );
}

class _RecordPaymentSheet extends ConsumerStatefulWidget {
  const _RecordPaymentSheet(
      {required this.memberId,
      required this.memberName,
      required this.memberships,
      this.preselect});

  final String memberId;
  final String memberName;
  final List<Json> memberships;
  final String? preselect;

  @override
  ConsumerState<_RecordPaymentSheet> createState() =>
      _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends ConsumerState<_RecordPaymentSheet> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _ref = TextEditingController();
  final _notes = TextEditingController();
  String _method = 'cash';
  String? _subId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _subId = widget.preselect ??
        (widget.memberships.isNotEmpty
            ? widget.memberships.first['id'] as String
            : null);
    _syncAmount();
  }

  void _syncAmount() {
    final m = widget.memberships.where((m) => m['id'] == _subId).firstOrNull;
    if (m != null) _amount.text = '${m['balance_due']}';
  }

  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final p = await ref.read(apiProvider).post<Json>('/payments', body: {
        'member_id': widget.memberId,
        'subscription_id': _subId,
        'amount': _amount.text.trim(),
        'method': _method,
        'reference': _ref.text.trim().isEmpty ? null : _ref.text.trim(),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      });
      if (!mounted) return;
      showSuccess(context, 'Payment recorded · Receipt ${p['receipt_no']}');
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.fields.values.firstOrNull ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = ref.watch(workspaceProvider)?.currency ?? 'INR';
    final t = Theme.of(context).textTheme;
    final needsRef = _method != 'cash';
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding:
            const EdgeInsets.fromLTRB(FnSpace.xl, 0, FnSpace.xl, FnSpace.xl),
        child: Form(
          key: _form,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Record payment', style: t.titleLarge),
            Text(widget.memberName, style: t.bodySmall),
            const SizedBox(height: FnSpace.lg),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: FnSpace.md),
                child: Text(_error!,
                    style: const TextStyle(color: FnColors.danger)),
              ),
            if (widget.memberships.isNotEmpty) ...[
              DropdownButtonFormField<String?>(
                value: _subId,
                decoration: const InputDecoration(labelText: 'Apply to'),
                items: [
                  for (final m in widget.memberships)
                    DropdownMenuItem(
                      value: m['id'] as String,
                      child: Text(
                          '${m['plan_name']} · due ${money(m['balance_due'], currency: currency)}'),
                    ),
                  const DropdownMenuItem(
                      value: null,
                      child: Text('Other (not linked to a membership)')),
                ],
                onChanged: (v) => setState(() {
                  _subId = v;
                  _syncAmount();
                }),
              ),
              const SizedBox(height: FnSpace.md),
            ],
            TextFormField(
              controller: _amount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: 'Amount',
                  prefixText:
                      '${money(0, currency: currency).replaceAll('0', '')} '),
              validator: (v) => Validators.amount(v),
            ),
            const SizedBox(height: FnSpace.md),
            Text('Method', style: t.bodySmall),
            const SizedBox(height: FnSpace.xs),
            Wrap(spacing: FnSpace.sm, children: [
              for (final (v, l) in paymentMethods)
                ChoiceChip(
                    label: Text(l),
                    selected: _method == v,
                    onSelected: (_) => setState(() => _method = v)),
            ]),
            const SizedBox(height: FnSpace.md),
            if (needsRef) ...[
              TextFormField(
                controller: _ref,
                decoration:
                    const InputDecoration(labelText: 'Transaction reference'),
                validator: (v) =>
                    needsRef ? Validators.required(v, 'Reference') : null,
              ),
              const SizedBox(height: FnSpace.md),
            ],
            TextFormField(
                controller: _notes,
                decoration:
                    const InputDecoration(labelText: 'Notes (optional)')),
            const SizedBox(height: FnSpace.xl),
            FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Saving…' : 'Record payment')),
          ]),
        ),
      ),
    );
  }
}
