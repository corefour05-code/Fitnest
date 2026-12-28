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
import '../common/gym_providers.dart';

final clientDetailProvider = FutureProvider.autoDispose.family<Json, String>(
    (ref, id) => ref.watch(apiProvider).get<Json>('/trainer/clients/$id'));

/// Which of the trainer's assigned members to list.
enum ClientFilter { all, pt, general }

/// Trainer's clients: members the owner assigned to them. PT clients first.
class MyClientsScreen extends ConsumerStatefulWidget {
  const MyClientsScreen(
      {super.key, this.embedded = true, this.filter = ClientFilter.all});

  final bool embedded;
  final ClientFilter filter;

  @override
  ConsumerState<MyClientsScreen> createState() => _MyClientsScreenState();
}

class _MyClientsScreenState extends ConsumerState<MyClientsScreen> {
  String _q = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  List<Json> _filtered(List<Json> l) => switch (widget.filter) {
        ClientFilter.all => l,
        ClientFilter.pt => l.where((c) => c['is_pt'] == true).toList(),
        ClientFilter.general => l.where((c) => c['is_pt'] != true).toList(),
      };

  @override
  Widget build(BuildContext context) {
    final clients = ref.watch(myClientsProvider(_q));
    final t = Theme.of(context).textTheme;
    final ptOnly = widget.filter == ClientFilter.pt;
    final body = Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(
            FnSpace.lg, FnSpace.md, FnSpace.lg, FnSpace.sm),
        child: SearchField(
          hint: ptOnly ? 'Search PT clients' : 'Search my clients',
          onChanged: (v) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 350),
                () => setState(() => _q = v.trim()));
          },
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(myClientsProvider(_q).future),
          child: AsyncView<List<Json>>(
            value: clients,
            onRetry: () => ref.invalidate(myClientsProvider(_q)),
            isEmpty: (l) => _filtered(l).isEmpty,
            empty: EmptyState(
              icon: Icons.sports_gymnastics,
              title: _q.isNotEmpty
                  ? 'No clients match "$_q"'
                  : (ptOnly ? 'No PT clients' : 'No clients assigned yet'),
              body: _q.isNotEmpty
                  ? null
                  : (ptOnly
                      ? 'A member appears here when the owner makes you their trainer and their current '
                          'membership is a personal training plan.'
                      : 'When the owner sets you as a member\'s trainer, they appear here.'),
            ),
            builder: (all) {
              final list = _filtered(all);
              final pt = list.where((c) => c['is_pt'] == true).toList();
              final general = list.where((c) => c['is_pt'] != true).toList();
              final sectioned = widget.filter == ClientFilter.all;
              return ListView(
                  padding:
                      const EdgeInsets.fromLTRB(FnSpace.lg, 0, FnSpace.lg, 96),
                  children: [
                    if (pt.isNotEmpty) ...[
                      if (sectioned)
                        SectionHeader('Personal training (${pt.length})')
                      else
                        const SizedBox(height: FnSpace.sm),
                      for (final c in pt) _ClientTile(c),
                    ],
                    if (general.isNotEmpty) ...[
                      if (sectioned)
                        SectionHeader('Members (${general.length})')
                      else
                        const SizedBox(height: FnSpace.sm),
                      for (final c in general) _ClientTile(c),
                    ],
                    const SizedBox(height: FnSpace.sm),
                    Text(
                        ptOnly
                            ? 'Tap a client to send today\'s workout.'
                            : 'Only members assigned to you are shown.',
                        style: t.bodySmall,
                        textAlign: TextAlign.center),
                  ]);
            },
          ),
        ),
      ),
    ]);
    if (widget.embedded) return body;
    return Scaffold(
        appBar: AppBar(title: const Text('My clients')), body: body);
  }
}

class _ClientTile extends StatelessWidget {
  const _ClientTile(this.c);

  final Json c;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final pt = c['is_pt'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: FnSpace.sm),
      child: Card(
        child: InkWell(
          borderRadius: FnRadius.card,
          onTap: () => context.push('/trainer/clients/${c['id']}'),
          child: Padding(
            padding: const EdgeInsets.all(FnSpace.md),
            child: Row(children: [
              Avatar(c['full_name'] as String),
              const SizedBox(width: FnSpace.md),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                            child: Text(c['full_name'] as String,
                                style: t.titleSmall)),
                        if (pt) ...[const SizedBox(width: 6), const PtTag()],
                      ]),
                      const SizedBox(height: 2),
                      Text(
                        c['came_today'] == true
                            ? 'In today'
                            : (c['last_visit'] == null
                                ? 'No visits yet'
                                : 'Last visit ${dateLabel(c['last_visit'])}'),
                        style: t.bodySmall?.copyWith(
                            color: c['came_today'] == true
                                ? FnColors.success
                                : null),
                      ),
                    ]),
              ),
              if (pt)
                Icon(
                    c['workout_sent_today'] == true
                        ? Icons.check_circle
                        : Icons.pending_outlined,
                    size: 20,
                    color: c['workout_sent_today'] == true
                        ? FnColors.success
                        : FnColors.muted),
              const Icon(Icons.chevron_right, color: FnColors.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

class PtTag extends StatelessWidget {
  const PtTag({super.key});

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

/// One client: visits, and the workouts the trainer has sent (send today's workout from here).
class ClientDetailScreen extends ConsumerWidget {
  const ClientDetailScreen({super.key, required this.memberId});

  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(clientDetailProvider(memberId));
    final ws = ref.watch(workspaceProvider)!;
    final isPt = d.valueOrNull?['is_pt'] == true;
    final canSend = ws.hasFeature('workouts') && ws.writeAllowed && isPt;
    return Scaffold(
      appBar: AppBar(title: const Text('Client')),
      floatingActionButton: d.hasValue && canSend
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.send),
              label: const Text('Send workout'),
              onPressed: () async {
                if (await showWorkoutSheet(context, ref, memberId: memberId) ==
                    true) {
                  ref.invalidate(clientDetailProvider(memberId));
                  ref.invalidate(myClientsProvider);
                }
              },
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(clientDetailProvider(memberId).future),
        child: AsyncView<Json>(
          value: d,
          onRetry: () => ref.invalidate(clientDetailProvider(memberId)),
          builder: (data) {
            final m = data['member'] as Json;
            final sessions = (data['sessions'] as List).cast<Json>();
            final visits = (data['recent_visits'] as List).cast<String>();
            final t = Theme.of(context).textTheme;
            return ListView(
                padding: const EdgeInsets.fromLTRB(
                    FnSpace.lg, FnSpace.md, FnSpace.lg, 96),
                children: [
                  HeroCard(
                    child: Row(children: [
                      Avatar(m['full_name'] as String, size: 52),
                      const SizedBox(width: FnSpace.lg),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(m['full_name'] as String,
                                  style: t.titleLarge
                                      ?.copyWith(color: FnColors.white)),
                              Text('${m['member_code']} · ${m['phone']}',
                                  style: t.bodySmall?.copyWith(
                                      color: const Color(0xB3FFFFFF))),
                              const SizedBox(height: 6),
                              Text(
                                data['is_pt'] == true
                                    ? 'Personal training · ${data['pt_plan']}'
                                    : 'Membership ${m['membership_status']}'
                                        '${m['membership_end_date'] == null ? '' : ' · ends ${dateLabel(m['membership_end_date'])}'}',
                                style: const TextStyle(
                                    color: FnColors.lime,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5),
                              ),
                            ]),
                      ),
                    ]),
                  ),
                  if ((m['notes'] as String?)?.isNotEmpty ?? false) ...[
                    const SectionHeader('Notes'),
                    Card(
                        child: Padding(
                            padding: const EdgeInsets.all(FnSpace.lg),
                            child: Text(m['notes'] as String))),
                  ],
                  const SectionHeader('Recent visits'),
                  if (visits.isEmpty)
                    const Card(
                        child: EmptyState(
                            icon: Icons.event_busy_outlined,
                            title: 'No visits yet'))
                  else
                    Wrap(
                        spacing: FnSpace.sm,
                        runSpacing: FnSpace.sm,
                        children: [
                          for (final v in visits.take(10))
                            Chip(
                                label:
                                    Text('${dateLabel(v)} · ${timeLabel(v)}'),
                                visualDensity: VisualDensity.compact),
                        ]),
                  const SectionHeader('Workouts sent'),
                  if (!ws.hasFeature('workouts'))
                    const Card(
                        child: SizedBox(
                            height: 280,
                            child: LockedFeature(
                                title: 'Daily PT workouts',
                                planNeeded: 'Standard')))
                  else if (sessions.isEmpty)
                    const Card(
                        child: EmptyState(
                            icon: Icons.fitness_center,
                            title: 'No workouts sent yet',
                            body:
                                'Tap "Send workout" to send today\'s plan. The member gets a notification.'))
                  else
                    for (final s in sessions)
                      _SessionCard(s, memberId: memberId),
                ]);
          },
        ),
      ),
    );
  }
}

class _SessionCard extends ConsumerWidget {
  const _SessionCard(this.s, {required this.memberId});

  final Json s;
  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final status = s['status'] as String;
    return Padding(
      padding: const EdgeInsets.only(bottom: FnSpace.sm),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(FnSpace.lg),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(s['title'] as String, style: t.titleSmall)),
              StatusBadge(
                  status == 'done'
                      ? 'completed'
                      : (status == 'missed' ? 'expired' : 'pending'),
                  label: titleCase(status)),
            ]),
            Text(dateLabel(s['session_date']), style: t.bodySmall),
            const SizedBox(height: FnSpace.sm),
            Text(s['workout'] as String),
            if ((s['notes'] as String?)?.isNotEmpty ?? false) ...[
              const SizedBox(height: FnSpace.xs),
              Text('Note: ${s['notes']}', style: t.bodySmall),
            ],
            if ((s['member_feedback'] as String?)?.isNotEmpty ?? false) ...[
              const SizedBox(height: FnSpace.sm),
              Container(
                padding: const EdgeInsets.all(FnSpace.sm),
                decoration: BoxDecoration(
                    color: FnColors.lime50,
                    borderRadius: BorderRadius.circular(FnRadius.sm)),
                child: Text('Client: ${s['member_feedback']}',
                    style: t.bodySmall?.copyWith(color: FnColors.ink)),
              ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: FnColors.danger,
                    visualDensity: VisualDensity.compact),
                onPressed: () async {
                  final ok = await confirmAction(context,
                      title: 'Delete workout?',
                      message: 'The member will no longer see it.',
                      destructive: true,
                      confirmLabel: 'Delete');
                  if (!ok || !context.mounted) return;
                  await runAction(
                      context,
                      () => ref
                          .read(apiProvider)
                          .delete('/trainer/sessions/${s['id']}'),
                      success: 'Workout deleted');
                  ref.invalidate(clientDetailProvider(memberId));
                },
                child: const Text('Delete'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Write and send a day's workout to a client.
Future<bool?> showWorkoutSheet(BuildContext context, WidgetRef ref,
    {required String memberId}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _WorkoutSheet(memberId: memberId),
  );
}

class _WorkoutSheet extends ConsumerStatefulWidget {
  const _WorkoutSheet({required this.memberId});

  final String memberId;

  @override
  ConsumerState<_WorkoutSheet> createState() => _WorkoutSheetState();
}

class _WorkoutSheetState extends ConsumerState<_WorkoutSheet> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _workout = TextEditingController();
  final _notes = TextEditingController();
  DateTime _date = DateTime.now();
  bool _busy = false;

  static const _templates = {
    'Chest & triceps':
        'Bench press 4×10\nIncline dumbbell press 3×12\nCable fly 3×15\nTricep pushdown 3×12\nDips 3× max',
    'Back & biceps':
        'Deadlift 4×6\nLat pulldown 4×10\nSeated row 3×12\nBarbell curl 3×10\nHammer curl 3×12',
    'Legs':
        'Squat 4×8\nLeg press 4×12\nRomanian deadlift 3×10\nLeg curl 3×12\nCalf raise 4×15',
    'Shoulders & core':
        'Overhead press 4×8\nLateral raise 3×15\nFace pull 3×15\nPlank 3×45s\nHanging leg raise 3×12',
    'Cardio & mobility':
        'Treadmill incline walk 20 min\nRowing 10 min\nStretching 10 min',
  };

  @override
  void dispose() {
    _title.dispose();
    _workout.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final r = await runAction(
      context,
      () => ref
          .read(apiProvider)
          .post<Json>('/trainer/clients/${widget.memberId}/sessions', body: {
        'title': _title.text.trim(),
        'workout': _workout.text.trim(),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'session_date': isoDate(_date),
      }),
      success: 'Workout sent. The member has been notified.',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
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
            Text('Send workout', style: t.titleLarge),
            const SizedBox(height: FnSpace.sm),
            Wrap(spacing: FnSpace.sm, runSpacing: FnSpace.xs, children: [
              for (final e in _templates.entries)
                ActionChip(
                  label: Text(e.key),
                  onPressed: () => setState(() {
                    _title.text = e.key;
                    _workout.text = e.value;
                  }),
                ),
            ]),
            const SizedBox(height: FnSpace.md),
            InkWell(
              onTap: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: now.subtract(const Duration(days: 7)),
                    lastDate: now.add(const Duration(days: 30)));
                if (d != null) setState(() => _date = d);
              },
              child: InputDecorator(
                decoration: const InputDecoration(
                    labelText: 'Day', prefixIcon: Icon(Icons.event, size: 20)),
                child: Text(isoDate(_date) == isoDate(DateTime.now())
                    ? 'Today'
                    : dateLabel(isoDate(_date))),
              ),
            ),
            const SizedBox(height: FnSpace.md),
            TextFormField(
              controller: _title,
              decoration: const InputDecoration(
                  labelText: 'Title', hintText: 'e.g. Leg day'),
              validator: (v) =>
                  (v ?? '').trim().length < 2 ? 'Add a short title' : null,
            ),
            const SizedBox(height: FnSpace.md),
            TextFormField(
              controller: _workout,
              minLines: 5,
              maxLines: 12,
              decoration: const InputDecoration(
                  labelText: 'Workout',
                  hintText: 'One exercise per line: Squat 4×10'),
              validator: (v) =>
                  (v ?? '').trim().length < 2 ? 'Write the workout' : null,
            ),
            const SizedBox(height: FnSpace.md),
            TextFormField(
                controller: _notes,
                decoration: const InputDecoration(
                    labelText: 'Note for the member (optional)')),
            const SizedBox(height: FnSpace.xl),
            FilledButton.icon(
              icon: const Icon(Icons.send, size: 18),
              onPressed: _busy ? null : _send,
              label: Text(_busy ? 'Sending…' : 'Send to member'),
            ),
          ]),
        ),
      ),
    );
  }
}
