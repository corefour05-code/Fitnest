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
import '../common/member_picker.dart';

final workoutPlansProvider = FutureProvider.autoDispose<List<Json>>(
    (ref) async =>
        (await ref.watch(apiProvider).get<List<dynamic>>('/workouts/plans'))
            .cast<Json>());

const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Workout plan templates and assignment to members (one active plan per member).
class WorkoutsScreen extends ConsumerWidget {
  const WorkoutsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(workoutPlansProvider);
    final ws = ref.watch(workspaceProvider)!;
    return Scaffold(
      appBar: AppBar(title: const Text('Workout plans')),
      floatingActionButton: ws.writeAllowed
          ? FloatingActionButton.extended(
              backgroundColor: FnColors.lime,
              foregroundColor: FnColors.ink,
              icon: const Icon(Icons.add),
              label: const Text('New plan'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                        builder: (_) => const WorkoutPlanEditor()));
                if (ok == true) ref.invalidate(workoutPlansProvider);
              },
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(workoutPlansProvider.future),
        child: AsyncView<List<Json>>(
          value: plans,
          onRetry: () => ref.invalidate(workoutPlansProvider),
          isEmpty: (l) => l.isEmpty,
          empty: const EmptyState(
              icon: Icons.fitness_center,
              title: 'No workout plans',
              body: 'Create reusable plans and assign them to members.'),
          builder: (list) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(
                FnSpace.lg, FnSpace.lg, FnSpace.lg, 96),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
            itemBuilder: (context, i) {
              final p = list[i];
              final t = Theme.of(context).textTheme;
              final ex = (p['exercises'] as List).cast<Json>();
              final days = ex
                  .map((e) => e['day_of_week'] as int)
                  .toSet()
                  .toList()
                ..sort();
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(FnSpace.lg),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p['name'] as String, style: t.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (p['level'] != null)
                              titleCase(p['level'] as String),
                            if (p['goal'] != null) p['goal'],
                            '${ex.length} exercises',
                            if (days.isNotEmpty)
                              days.map((d) => weekdays[d - 1]).join(', ')
                          ].join(' · '),
                          style: t.bodySmall,
                        ),
                        if (ws.writeAllowed) ...[
                          const SizedBox(height: FnSpace.md),
                          Row(children: [
                            TextButton.icon(
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text('Edit'),
                              onPressed: () async {
                                final ok = await Navigator.of(context)
                                    .push<bool>(MaterialPageRoute(
                                        builder: (_) =>
                                            WorkoutPlanEditor(plan: p)));
                                if (ok == true)
                                  ref.invalidate(workoutPlansProvider);
                              },
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.person_add_alt, size: 18),
                              label: const Text('Assign'),
                              onPressed: () async {
                                final m = await pickMember(context,
                                    title: 'Assign "${p['name']}" to');
                                if (m == null || !context.mounted) return;
                                await runAction(
                                  context,
                                  () => ref.read(apiProvider).post<Json>(
                                      '/workouts/assignments',
                                      body: {
                                        'member_id': m['id'],
                                        'plan_id': p['id']
                                      }),
                                  success: 'Assigned to ${m['full_name']}',
                                );
                              },
                            ),
                          ]),
                        ],
                      ]),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class WorkoutPlanEditor extends ConsumerStatefulWidget {
  const WorkoutPlanEditor({super.key, this.plan});

  final Json? plan;

  @override
  ConsumerState<WorkoutPlanEditor> createState() => _WorkoutPlanEditorState();
}

class _Exercise {
  _Exercise(
      {this.day = 1,
      String name = '',
      String sets = '',
      String reps = '',
      String notes = ''})
      : name = TextEditingController(text: name),
        sets = TextEditingController(text: sets),
        reps = TextEditingController(text: reps),
        notes = TextEditingController(text: notes);

  int day;
  final TextEditingController name;
  final TextEditingController sets;
  final TextEditingController reps;
  final TextEditingController notes;

  void dispose() {
    name.dispose();
    sets.dispose();
    reps.dispose();
    notes.dispose();
  }
}

class _WorkoutPlanEditorState extends ConsumerState<WorkoutPlanEditor> {
  final _form = GlobalKey<FormState>();
  late final _name =
      TextEditingController(text: widget.plan?['name'] as String?);
  late final _goal =
      TextEditingController(text: widget.plan?['goal'] as String?);
  late String? _level = widget.plan?['level'] as String?;
  late final List<_Exercise> _exercises = [
    for (final e in ((widget.plan?['exercises'] as List?) ?? []).cast<Json>())
      _Exercise(
        day: e['day_of_week'] as int,
        name: e['name'] as String,
        sets: '${e['sets'] ?? ''}',
        reps: (e['reps'] as String?) ?? '',
        notes: (e['instructions'] as String?) ?? '',
      ),
  ];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _goal.dispose();
    for (final e in _exercises) {
      e.dispose();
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
      'goal': _goal.text.trim().isEmpty ? null : _goal.text.trim(),
      'level': _level,
      'exercises': [
        for (final e in _exercises)
          {
            'day_of_week': e.day,
            'name': e.name.text.trim(),
            'sets': int.tryParse(e.sets.text),
            'reps': e.reps.text.trim().isEmpty ? null : e.reps.text.trim(),
            'instructions':
                e.notes.text.trim().isEmpty ? null : e.notes.text.trim(),
          },
      ],
    };
    final api = ref.read(apiProvider);
    try {
      if (widget.plan == null) {
        await api.post<Json>('/workouts/plans', body: body);
      } else {
        await api.put<Json>('/workouts/plans/${widget.plan!['id']}',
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
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
            widget.plan == null ? 'New workout plan' : 'Edit workout plan'),
        actions: [
          TextButton(onPressed: _busy ? null : _save, child: const Text('Save'))
        ],
      ),
      body: Form(
        key: _form,
        child: FormBody(children: [
          if (_error != null) InlineError(_error!),
          TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Plan name'),
              validator: (v) => Validators.required(v, 'Name')),
          TextFormField(
              controller: _goal,
              decoration: const InputDecoration(labelText: 'Goal (optional)')),
          Wrap(spacing: FnSpace.sm, children: [
            for (final l in const ['beginner', 'intermediate', 'advanced'])
              ChoiceChip(
                  label: Text(titleCase(l)),
                  selected: _level == l,
                  onSelected: (s) => setState(() => _level = s ? l : null)),
          ]),
          const SectionHeader('Exercises'),
          if (_exercises.isEmpty)
            Text('Add exercises for each training day.', style: t.bodySmall),
          for (final (i, e) in _exercises.indexed)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(FnSpace.md),
                child: Column(children: [
                  Row(children: [
                    DropdownButton<int>(
                      value: e.day,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (var d = 1; d <= 7; d++)
                          DropdownMenuItem(
                              value: d, child: Text(weekdays[d - 1]))
                      ],
                      onChanged: (v) => setState(() => e.day = v!),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Remove exercise',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () =>
                          setState(() => _exercises.removeAt(i).dispose()),
                    ),
                  ]),
                  TextFormField(
                      controller: e.name,
                      decoration: const InputDecoration(labelText: 'Exercise'),
                      validator: (v) => Validators.required(v, 'Exercise')),
                  const SizedBox(height: FnSpace.sm),
                  Row(children: [
                    Expanded(
                      child: TextFormField(
                        controller: e.sets,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Sets'),
                        validator: (v) {
                          if ((v ?? '').isEmpty) return null;
                          final n = int.tryParse(v!);
                          return n == null || n < 1 || n > 50 ? '1–50' : null;
                        },
                      ),
                    ),
                    const SizedBox(width: FnSpace.sm),
                    Expanded(
                        child: TextFormField(
                            controller: e.reps,
                            decoration:
                                const InputDecoration(labelText: 'Reps'))),
                  ]),
                  const SizedBox(height: FnSpace.sm),
                  TextFormField(
                      controller: e.notes,
                      decoration: const InputDecoration(
                          labelText: 'Instructions (optional)')),
                ]),
              ),
            ),
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add exercise'),
            onPressed: () => setState(() => _exercises.add(
                _Exercise(day: _exercises.isEmpty ? 1 : _exercises.last.day))),
          ),
        ]),
      ),
    );
  }
}
