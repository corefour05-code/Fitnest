import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/auth_layout.dart';
import '../authentication/session.dart';
import '../members/member_detail_screen.dart';
import '../payments/record_payment_sheet.dart';

final expensesProvider = FutureProvider.autoDispose<Json>((ref) => ref
    .watch(apiProvider)
    .get<Json>('/expenses', query: {'page_size': 100, 'include_voided': true}));

const expenseCategories = [
  'rent',
  'salaries',
  'utilities',
  'equipment',
  'maintenance',
  'marketing',
  'supplies',
  'taxes',
  'other'
];

/// Expense log. Entries are voided with a reason, never deleted.
class ExpensesScreen extends ConsumerWidget {
  const ExpensesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider)!;
    final page = ref.watch(expensesProvider);
    final canManage = ws.can('expenses.manage') && ws.writeAllowed;
    return Scaffold(
      appBar: AppBar(title: const Text('Expenses')),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              backgroundColor: FnColors.lime,
              foregroundColor: FnColors.ink,
              icon: const Icon(Icons.add),
              label: const Text('Add expense'),
              onPressed: () async {
                final ok = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => const _ExpenseForm());
                if (ok == true) ref.invalidate(expensesProvider);
              },
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(expensesProvider.future),
        child: AsyncView<Json>(
          value: page,
          onRetry: () => ref.invalidate(expensesProvider),
          isEmpty: (d) => (d['items'] as List).isEmpty,
          empty: const EmptyState(
              icon: Icons.receipt_outlined, title: 'No expenses recorded'),
          builder: (d) {
            final items = (d['items'] as List).cast<Json>();
            final t = Theme.of(context).textTheme;
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(
                  FnSpace.lg, FnSpace.lg, FnSpace.lg, 96),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
              itemBuilder: (_, i) {
                final e = items[i];
                final voided = e['is_voided'] == true;
                return Card(
                  child: ListTile(
                    title: Text(titleCase(e['category'] as String)),
                    subtitle: Text(
                      [
                        dateLabel(e['expense_date']),
                        titleCase(e['payment_method'] as String),
                        if (e['description'] != null) e['description'],
                        if (voided) 'Voided: ${e['void_reason']}'
                      ].join(' · '),
                      style: t.bodySmall,
                    ),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(money(e['amount'], currency: ws.currency),
                          style: t.titleSmall?.copyWith(
                              decoration:
                                  voided ? TextDecoration.lineThrough : null)),
                      if (canManage && !voided)
                        PopupMenuButton<String>(
                          onSelected: (_) async {
                            final reason = await promptText(context,
                                title: 'Void expense',
                                label: 'Reason',
                                destructive: true);
                            if (reason == null || !context.mounted) return;
                            await runAction(
                                context,
                                () => ref.read(apiProvider).post<Json>(
                                    '/expenses/${e['id']}/void',
                                    body: {'reason': reason}),
                                success: 'Expense voided');
                            ref.invalidate(expensesProvider);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'void', child: Text('Void'))
                          ],
                        ),
                    ]),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _ExpenseForm extends ConsumerStatefulWidget {
  const _ExpenseForm();

  @override
  ConsumerState<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends ConsumerState<_ExpenseForm> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _desc = TextEditingController();
  String _category = 'rent';
  String _method = 'cash';
  DateTime _date = DateTime.now();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).post<Json>('/expenses', body: {
        'category': _category,
        'amount': _amount.text.trim(),
        'expense_date': isoDate(_date),
        'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(),
        'payment_method': _method,
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.fields.values.firstOrNull ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding:
              const EdgeInsets.fromLTRB(FnSpace.xl, 0, FnSpace.xl, FnSpace.xl),
          child: Form(
            key: _form,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Add expense',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: FnSpace.lg),
                  if (_error != null) InlineError(_error!),
                  DropdownButtonFormField<String>(
                    value: _category,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final c in expenseCategories)
                        DropdownMenuItem(value: c, child: Text(titleCase(c)))
                    ],
                    onChanged: (v) => setState(() => _category = v!),
                  ),
                  const SizedBox(height: FnSpace.md),
                  TextFormField(
                    controller: _amount,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Amount'),
                    validator: (v) => Validators.amount(v),
                  ),
                  const SizedBox(height: FnSpace.md),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(dateLabel(isoDate(_date))),
                    onPressed: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _date,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now());
                      if (d != null) setState(() => _date = d);
                    },
                  ),
                  const SizedBox(height: FnSpace.md),
                  Wrap(spacing: FnSpace.sm, children: [
                    for (final (v, l) in paymentMethods)
                      ChoiceChip(
                          label: Text(l),
                          selected: _method == v,
                          onSelected: (_) => setState(() => _method = v)),
                  ]),
                  const SizedBox(height: FnSpace.md),
                  TextFormField(
                      controller: _desc,
                      decoration: const InputDecoration(
                          labelText: 'Description (optional)')),
                  const SizedBox(height: FnSpace.xl),
                  FilledButton(
                      onPressed: _busy ? null : _save,
                      child: Text(_busy ? 'Saving…' : 'Save expense')),
                ]),
          ),
        ),
      );
}
