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
import '../authentication/auth_layout.dart';
import '../authentication/session.dart';
import '../common/gym_providers.dart';
import '../common/member_picker.dart';

typedef EnquiryQuery = ({String? status, bool dueOnly});

final enquiriesProvider = FutureProvider.autoDispose.family<Json, EnquiryQuery>(
    (ref, q) => ref.watch(apiProvider).get<Json>('/enquiries', query: {
          'status': q.status,
          'due_only': q.dueOnly ? true : null,
          'page_size': 100
        }));

const _sources = <(String, String)>[
  ('walk_in', 'Walk-in'),
  ('phone', 'Phone'),
  ('website', 'Website'),
  ('social', 'Social'),
  ('referral', 'Referral'),
  ('other', 'Other'),
];

/// Leads pipeline: capture, follow up, and convert to a member.
class EnquiriesScreen extends ConsumerStatefulWidget {
  const EnquiriesScreen({super.key});

  @override
  ConsumerState<EnquiriesScreen> createState() => _EnquiriesScreenState();
}

class _EnquiriesScreenState extends ConsumerState<EnquiriesScreen> {
  String? _status;
  bool _dueOnly = false;

  EnquiryQuery get _q => (status: _status, dueOnly: _dueOnly);

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    final page = ref.watch(enquiriesProvider(_q));
    return Scaffold(
      appBar: AppBar(title: const Text('Enquiries')),
      floatingActionButton: ws.writeAllowed
          ? FloatingActionButton.extended(
              backgroundColor: FnColors.lime,
              foregroundColor: FnColors.ink,
              icon: const Icon(Icons.add),
              label: const Text('New enquiry'),
              onPressed: () async {
                final ok = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => const _EnquiryForm());
                if (ok == true) ref.invalidate(enquiriesProvider);
              },
            )
          : null,
      body: Column(children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(
                FnSpace.lg, FnSpace.sm, FnSpace.lg, 0),
            children: [
              Padding(
                padding: const EdgeInsets.only(right: FnSpace.sm),
                child: FilterChip(
                  label: const Text('Follow-up due'),
                  selected: _dueOnly,
                  onSelected: (v) => setState(() => _dueOnly = v),
                ),
              ),
              for (final (v, l) in const [
                (null, 'All'),
                ('new', 'New'),
                ('contacted', 'Contacted'),
                ('follow_up', 'Follow-up'),
                ('converted', 'Converted'),
                ('not_interested', 'Not interested'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: FnSpace.sm),
                  child: ChoiceChip(
                      label: Text(l),
                      selected: _status == v,
                      onSelected: (_) => setState(() => _status = v)),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(enquiriesProvider(_q).future),
            child: AsyncView<Json>(
              value: page,
              onRetry: () => ref.invalidate(enquiriesProvider(_q)),
              isEmpty: (d) => (d['items'] as List).isEmpty,
              empty: const EmptyState(
                  icon: Icons.contact_phone_outlined,
                  title: 'No enquiries',
                  body: 'Walk-ins and calls you capture will appear here.'),
              builder: (d) {
                final items = (d['items'] as List).cast<Json>();
                final t = Theme.of(context).textTheme;
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                      FnSpace.lg, FnSpace.md, FnSpace.lg, 96),
                  itemCount: items.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(height: FnSpace.sm),
                  itemBuilder: (_, i) {
                    final e = items[i];
                    final due = parseDate(e['follow_up_date']);
                    final overdue = due != null &&
                        due.isBefore(DateTime.now()) &&
                        e['status'] != 'converted';
                    return Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: FnSpace.lg, vertical: FnSpace.xs),
                        title: Text(e['full_name'] as String),
                        subtitle: Text(
                          '${e['phone']} · ${titleCase(e['source'] as String)}'
                          '${due == null ? '' : ' · follow up ${dateLabel(e['follow_up_date'])}'}',
                          style: t.bodySmall?.copyWith(
                              color: overdue ? FnColors.danger : null),
                        ),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: 'Message on WhatsApp',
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
                              phone: '${e['phone'] ?? ''}',
                              message: WhatsAppTemplates.enquiryFollowUp(
                                gymName: ws.gymName,
                                name: e['full_name'] as String,
                              ),
                            ),
                          ),
                          StatusBadge(e['status'] as String),
                        ]),
                        onTap: () async {
                          await showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => _EnquiryDetail(enquiry: e));
                          ref.invalidate(enquiriesProvider);
                        },
                      ),
                    );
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

class _EnquiryForm extends ConsumerStatefulWidget {
  const _EnquiryForm();

  @override
  ConsumerState<_EnquiryForm> createState() => _EnquiryFormState();
}

class _EnquiryFormState extends ConsumerState<_EnquiryForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _notes = TextEditingController();
  String _source = 'walk_in';
  String? _planId;
  DateTime? _followUp;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).post<Json>('/enquiries', body: {
        'full_name': _name.text.trim(),
        'phone': _phone.text.trim(),
        'source': _source,
        'interested_plan_id': _planId,
        'follow_up_date': _followUp == null ? null : isoDate(_followUp!),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.fields.values.firstOrNull ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plans = ref.watch(activePlansProvider).valueOrNull ?? const [];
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
            Text('New enquiry', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: FnSpace.lg),
            if (_error != null) InlineError(_error!),
            TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) => Validators.required(v, 'Name')),
            const SizedBox(height: FnSpace.md),
            TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Mobile number'),
                validator: Validators.phone),
            const SizedBox(height: FnSpace.md),
            Wrap(spacing: FnSpace.sm, runSpacing: FnSpace.sm, children: [
              for (final (v, l) in _sources)
                ChoiceChip(
                    label: Text(l),
                    selected: _source == v,
                    onSelected: (_) => setState(() => _source = v)),
            ]),
            const SizedBox(height: FnSpace.md),
            DropdownButtonFormField<String?>(
              value: _planId,
              decoration:
                  const InputDecoration(labelText: 'Interested in (optional)'),
              items: [
                const DropdownMenuItem(
                    value: null, child: Text('Not sure yet')),
                for (final p in plans)
                  DropdownMenuItem(
                      value: p['id'] as String,
                      child: Text(p['name'] as String)),
              ],
              onChanged: (v) => setState(() => _planId = v),
            ),
            const SizedBox(height: FnSpace.md),
            OutlinedButton.icon(
              icon: const Icon(Icons.event, size: 18),
              label: Text(_followUp == null
                  ? 'Set follow-up date'
                  : 'Follow up ${dateLabel(isoDate(_followUp!))}'),
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                    context: context,
                    initialDate: now.add(const Duration(days: 1)),
                    firstDate: now,
                    lastDate: now.add(const Duration(days: 365)));
                if (d != null) setState(() => _followUp = d);
              },
            ),
            const SizedBox(height: FnSpace.md),
            TextFormField(
                controller: _notes,
                maxLines: 3,
                decoration:
                    const InputDecoration(labelText: 'Notes (optional)')),
            const SizedBox(height: FnSpace.xl),
            FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save enquiry')),
          ]),
        ),
      ),
    );
  }
}

class _EnquiryDetail extends ConsumerStatefulWidget {
  const _EnquiryDetail({required this.enquiry});

  final Json enquiry;

  @override
  ConsumerState<_EnquiryDetail> createState() => _EnquiryDetailState();
}

class _EnquiryDetailState extends ConsumerState<_EnquiryDetail> {
  late Future<Json> _detail = _load();

  Future<Json> _load() =>
      ref.read(apiProvider).get<Json>('/enquiries/${widget.enquiry['id']}');

  Future<void> _followup() async {
    final note = TextEditingController();
    String? outcome = 'contacted';
    DateTime? next;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Log follow-up'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: note,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'What happened?')),
            const SizedBox(height: FnSpace.md),
            DropdownButtonFormField<String?>(
              value: outcome,
              decoration: const InputDecoration(labelText: 'Outcome'),
              items: const [
                DropdownMenuItem(value: 'contacted', child: Text('Contacted')),
                DropdownMenuItem(
                    value: 'follow_up', child: Text('Needs follow-up')),
                DropdownMenuItem(
                    value: 'not_interested', child: Text('Not interested')),
              ],
              onChanged: (v) => set(() => outcome = v),
            ),
            if (outcome == 'follow_up')
              TextButton(
                onPressed: () async {
                  final now = DateTime.now();
                  final p = await showDatePicker(
                      context: d,
                      initialDate: now.add(const Duration(days: 2)),
                      firstDate: now,
                      lastDate: now.add(const Duration(days: 365)));
                  if (p != null) set(() => next = p);
                },
                child: Text(next == null
                    ? 'Next follow-up date'
                    : 'Next: ${dateLabel(isoDate(next!))}'),
              ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(d, note.text.trim().isNotEmpty),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await runAction(
        context,
        () => ref
            .read(apiProvider)
            .post<Json>('/enquiries/${widget.enquiry['id']}/followups', body: {
          'note': note.text.trim(),
          'outcome_status': outcome,
          'next_follow_up_date': next == null ? null : isoDate(next!),
        }),
        success: 'Follow-up saved',
      );
      setState(() => _detail = _load());
    }
    note.dispose();
  }

  Future<void> _convert() async {
    final ok = await confirmAction(context,
        title: 'Convert to member',
        message:
            'Register this person as a member first, then link the enquiry to their member record.',
        confirmLabel: 'Choose member');
    if (!ok || !mounted) return;
    final m = await pickMember(context, title: 'Link to member');
    if (m == null || !mounted) return;
    await runAction(
        context,
        () => ref.read(apiProvider).post<Json>(
            '/enquiries/${widget.enquiry['id']}/convert',
            body: {'member_id': m['id']}),
        success: 'Enquiry converted');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.enquiry;
    final t = Theme.of(context).textTheme;
    final ws = ref.watch(workspaceProvider)!;
    final open = e['status'] != 'converted';
    return FractionallySizedBox(
      heightFactor: 0.8,
      child: FutureBuilder<Json>(
        future: _detail,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorState(
                error: snap.error!,
                onRetry: () => setState(() => _detail = _load()));
          }
          if (!snap.hasData) return const LoadingState();
          final followups =
              ((snap.data!['followups'] as List?) ?? []).cast<Json>();
          return ListView(
              padding: const EdgeInsets.fromLTRB(
                  FnSpace.xl, 0, FnSpace.xl, FnSpace.xl),
              children: [
                Row(children: [
                  Expanded(
                      child:
                          Text(e['full_name'] as String, style: t.titleLarge)),
                  StatusBadge(e['status'] as String),
                ]),
                Text('${e['phone']} · enquired ${dateLabel(e['enquiry_date'])}',
                    style: t.bodySmall),
                if ((e['notes'] as String?)?.isNotEmpty ?? false) ...[
                  const SizedBox(height: FnSpace.md),
                  Text(e['notes'] as String),
                ],
                if (open && ws.writeAllowed) ...[
                  const SizedBox(height: FnSpace.lg),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton(
                            onPressed: _followup,
                            child: const Text('Log follow-up'))),
                    const SizedBox(width: FnSpace.sm),
                    Expanded(
                        child: FilledButton(
                            onPressed: _convert, child: const Text('Convert'))),
                  ]),
                  if (ws.can('members.create'))
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                        context.push('/manage/members/new');
                      },
                      child: const Text('Register as new member'),
                    ),
                ],
                const SectionHeader('Follow-ups'),
                if (followups.isEmpty)
                  Text('No follow-ups logged yet.', style: t.bodySmall)
                else
                  ListCard(children: [
                    for (final f in followups)
                      ListTile(
                        dense: true,
                        title: Text(f['note'] as String),
                        subtitle: Text(
                            '${dateTimeLabel(f['created_at'])}${f['outcome_status'] == null ? '' : ' · ${titleCase(f['outcome_status'] as String)}'}'),
                      ),
                  ]),
              ]);
        },
      ),
    );
  }
}
