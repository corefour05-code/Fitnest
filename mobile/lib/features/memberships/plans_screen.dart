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
import '../common/gym_providers.dart';

const _planTypes = <(String, String, int)>[
  ('monthly', 'Monthly', 30),
  ('quarterly', 'Quarterly', 90),
  ('half_yearly', 'Half-yearly', 180),
  ('annual', 'Annual', 365),
  ('custom', 'Custom', 30),
];

/// Membership plans. Editing a plan never changes existing memberships — they keep a snapshot of their terms.
class PlansScreen extends ConsumerWidget {
  const PlansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(plansProvider);
    final ws = ref.watch(workspaceProvider)!;
    return Scaffold(
      appBar: AppBar(title: const Text('Membership plans')),
      floatingActionButton: ws.writeAllowed
          ? FloatingActionButton.extended(
              backgroundColor: FnColors.lime,
              foregroundColor: FnColors.ink,
              onPressed: () => _openEditor(context, ref, null),
              icon: const Icon(Icons.add),
              label: const Text('New plan'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(plansProvider.future),
        child: AsyncView<List<Json>>(
          value: plans,
          onRetry: () => ref.invalidate(plansProvider),
          isEmpty: (l) => l.isEmpty,
          empty: const EmptyState(
            icon: Icons.card_membership,
            title: 'No plans yet',
            body:
                'Create your first membership plan to start registering members.',
          ),
          builder: (list) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(
                FnSpace.lg, FnSpace.lg, FnSpace.lg, 96),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
            itemBuilder: (context, i) {
              final p = list[i];
              final t = Theme.of(context).textTheme;
              return Card(
                child: InkWell(
                  borderRadius: FnRadius.card,
                  onTap: ws.writeAllowed
                      ? () => _openEditor(context, ref, p)
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.all(FnSpace.lg),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text(p['name'] as String,
                                    style: t.titleMedium)),
                            if (p['is_personal_training'] == true)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                    color: FnColors.ink,
                                    borderRadius: BorderRadius.circular(6)),
                                child: const Text('PT',
                                    style: TextStyle(
                                        color: FnColors.lime,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800)),
                              ),
                            if (p['is_active'] != true)
                              const StatusBadge('inactive'),
                          ]),
                          const SizedBox(height: FnSpace.xs),
                          Text(
                              '${titleCase(p['plan_type'] as String)} · ${p['duration_days']} days',
                              style: t.bodySmall),
                          const SizedBox(height: FnSpace.md),
                          Row(children: [
                            Text(money(p['price'], currency: ws.currency),
                                style: t.headlineSmall),
                            const Spacer(),
                            Text('${p['active_subscriptions']} active',
                                style: t.bodySmall),
                          ]),
                          if ((p['benefits'] as List).isNotEmpty) ...[
                            const SizedBox(height: FnSpace.sm),
                            Text((p['benefits'] as List).join(' · '),
                                style: t.bodySmall),
                          ],
                        ]),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openEditor(
      BuildContext context, WidgetRef ref, Json? plan) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PlanEditor(plan: plan),
    );
    if (saved == true) ref.invalidate(plansProvider);
  }
}

class _PlanEditor extends ConsumerStatefulWidget {
  const _PlanEditor({this.plan});

  final Json? plan;

  @override
  ConsumerState<_PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends ConsumerState<_PlanEditor> {
  final _form = GlobalKey<FormState>();
  late final _name =
      TextEditingController(text: widget.plan?['name'] as String?);
  late final _days =
      TextEditingController(text: '${widget.plan?['duration_days'] ?? 30}');
  late final _price =
      TextEditingController(text: widget.plan?['price'] as String?);
  late final _desc =
      TextEditingController(text: widget.plan?['description'] as String?);
  late final _benefits = TextEditingController(
      text: ((widget.plan?['benefits'] as List?) ?? []).join('\n'));
  late String _type = widget.plan?['plan_type'] as String? ?? 'monthly';
  late bool _active = widget.plan?['is_active'] as bool? ?? true;
  late bool _pt = widget.plan?['is_personal_training'] as bool? ?? false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _days, _price, _desc, _benefits]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = {
      'name': _name.text.trim(),
      'duration_days': int.parse(_days.text),
      'price': _price.text.trim(),
      'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(),
      'benefits': _benefits.text
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      'is_active': _active,
      'is_personal_training': _pt,
    };
    final api = ref.read(apiProvider);
    try {
      if (widget.plan == null) {
        await api.post<Json>('/membership-plans',
            body: {...body, 'plan_type': _type});
      } else {
        await api.patch<Json>('/membership-plans/${widget.plan!['id']}',
            body: body);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.fields.values.firstOrNull ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.plan == null;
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
            Text(isNew ? 'New plan' : 'Edit plan',
                style: Theme.of(context).textTheme.titleLarge),
            if (!isNew)
              Text(
                  'Changes apply to new memberships only. Existing members keep their original terms.',
                  style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: FnSpace.lg),
            if (_error != null) InlineError(_error!),
            TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Plan name'),
                validator: (v) => Validators.required(v, 'Name')),
            const SizedBox(height: FnSpace.md),
            if (isNew) ...[
              Wrap(spacing: FnSpace.sm, runSpacing: FnSpace.sm, children: [
                for (final (v, l, d) in _planTypes)
                  ChoiceChip(
                    label: Text(l),
                    selected: _type == v,
                    onSelected: (_) => setState(() {
                      _type = v;
                      if (v != 'custom') _days.text = '$d';
                    }),
                  ),
              ]),
              const SizedBox(height: FnSpace.md),
            ],
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _days,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Duration (days)'),
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < 1 || n > 3660 ? '1–3660' : null;
                  },
                ),
              ),
              const SizedBox(width: FnSpace.md),
              Expanded(
                child: TextFormField(
                  controller: _price,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price'),
                  validator: (v) => Validators.amount(v, allowZero: true),
                ),
              ),
            ]),
            const SizedBox(height: FnSpace.md),
            TextFormField(
                controller: _desc,
                maxLines: 2,
                decoration:
                    const InputDecoration(labelText: 'Description (optional)')),
            const SizedBox(height: FnSpace.md),
            TextFormField(
              controller: _benefits,
              maxLines: 4,
              decoration:
                  const InputDecoration(labelText: 'Benefits (one per line)'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _pt,
              onChanged: (v) => setState(() => _pt = v),
              title: const Text('Personal training (PT) plan'),
              subtitle: const Text(
                  'Includes gym access and a personal trainer. Assign the trainer on the member.'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _active,
              onChanged: (v) => setState(() => _active = v),
              title: const Text('Available for new memberships'),
            ),
            const SizedBox(height: FnSpace.md),
            FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save plan')),
          ]),
        ),
      ),
    );
  }
}
