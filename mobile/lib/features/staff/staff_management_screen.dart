import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/auth_layout.dart';
import '../authentication/session.dart';
import '../payments/record_payment_sheet.dart';

final staffListProvider = FutureProvider.autoDispose<List<Json>>((ref) async =>
    (await ref.watch(apiProvider).get<List<dynamic>>('/staff')).cast<Json>());

final permissionCatalogProvider = FutureProvider.autoDispose<List<Json>>(
    (ref) async => (await ref
            .watch(apiProvider)
            .get<List<dynamic>>('/staff/permissions/catalog'))
        .cast<Json>());

final leavesProvider = FutureProvider.autoDispose<List<Json>>((ref) async =>
    (await ref.watch(apiProvider).get<List<dynamic>>('/staff/leaves'))
        .cast<Json>());

final payrollProvider = FutureProvider.autoDispose.family<List<Json>, String>(
    (ref, month) async => (await ref.watch(apiProvider).get<List<dynamic>>(
            '/staff/payroll',
            query: {'period_month': month}))
        .cast<Json>());

/// Staff, permissions, leave approvals and payroll. Most actions are owner-only (enforced by the API).
class StaffManagementScreen extends ConsumerWidget {
  const StaffManagementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider)!;
    final owner = ws.isOwner;
    return DefaultTabController(
      length: owner ? 3 : 1,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Staff'),
          bottom: owner
              ? const TabBar(tabs: [
                  Tab(text: 'Team'),
                  Tab(text: 'Leave'),
                  Tab(text: 'Payroll')
                ])
              : null,
        ),
        floatingActionButton: owner && ws.writeAllowed
            ? FloatingActionButton.extended(
                backgroundColor: FnColors.lime,
                foregroundColor: FnColors.ink,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Add staff'),
                onPressed: () async {
                  final ok = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => const _StaffForm());
                  if (ok == true) ref.invalidate(staffListProvider);
                },
              )
            : null,
        body: owner
            ? const TabBarView(
                children: [_TeamTab(), _LeaveTab(), _PayrollTab()])
            : const _TeamTab(),
      ),
    );
  }
}

class _TeamTab extends ConsumerWidget {
  const _TeamTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(staffListProvider);
    final ws = ref.watch(workspaceProvider)!;
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(staffListProvider.future),
      child: AsyncView<List<Json>>(
        value: staff,
        onRetry: () => ref.invalidate(staffListProvider),
        isEmpty: (l) => l.isEmpty,
        empty: const EmptyState(
            icon: Icons.badge_outlined,
            title: 'No staff yet',
            body:
                'Add trainers and front-desk staff and choose what each can access.'),
        builder: (list) => ListView.separated(
          padding:
              const EdgeInsets.fromLTRB(FnSpace.lg, FnSpace.lg, FnSpace.lg, 96),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
          itemBuilder: (_, i) {
            final s = list[i];
            return Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: FnSpace.lg, vertical: FnSpace.xs),
                leading: Avatar(s['full_name'] as String),
                title: Text(s['full_name'] as String),
                subtitle: Text(
                    '${s['job_title']} · ${(s['permissions'] as List).length} permissions',
                    style: t.bodySmall),
                trailing: StatusBadge(s['employment_status'] as String),
                onTap: ws.isOwner && ws.writeAllowed
                    ? () async {
                        await showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) => _StaffDetail(staff: s));
                        ref.invalidate(staffListProvider);
                      }
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _StaffForm extends ConsumerStatefulWidget {
  const _StaffForm();

  @override
  ConsumerState<_StaffForm> createState() => _StaffFormState();
}

class _StaffFormState extends ConsumerState<_StaffForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _title = TextEditingController(text: 'Trainer');
  final _salary = TextEditingController(text: '0');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _title, _salary]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final r = await ref.read(apiProvider).post<Json>('/staff', body: {
        'full_name': _name.text.trim(),
        'phone': _phone.text.trim(),
        'email': _email.text.trim().isEmpty ? null : _email.text.trim(),
        'job_title': _title.text.trim(),
        'monthly_salary': _salary.text.trim(),
      });
      if (!mounted) return;
      final pw = r['temporary_password'] as String?;
      if (pw != null) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (d) => AlertDialog(
            title: const Text('Staff account created'),
            content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                      'Share these sign-in details. The password is shown only once and must be changed at first sign-in.'),
                  const SizedBox(height: FnSpace.md),
                  SelectableText(
                      'Login: ${_phone.text.trim()}\nTemporary password: $pw',
                      style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600)),
                ]),
            actions: [
              TextButton(
                onPressed: () => Clipboard.setData(ClipboardData(
                    text:
                        'Login: ${_phone.text.trim()}\nTemporary password: $pw')),
                child: const Text('Copy'),
              ),
              FilledButton(
                  onPressed: () => Navigator.pop(d), child: const Text('Done')),
            ],
          ),
        );
      }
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
                  Text('Add staff',
                      style: Theme.of(context).textTheme.titleLarge),
                  Text(
                      'Default access: view and register members, record attendance, manage enquiries. Adjust after creating.',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: FnSpace.lg),
                  if (_error != null) InlineError(_error!),
                  TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Full name'),
                      validator: (v) => Validators.required(v, 'Name')),
                  const SizedBox(height: FnSpace.md),
                  TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration:
                          const InputDecoration(labelText: 'Mobile number'),
                      validator: Validators.phone),
                  const SizedBox(height: FnSpace.md),
                  TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration:
                          const InputDecoration(labelText: 'Email (optional)'),
                      validator: Validators.optionalEmail),
                  const SizedBox(height: FnSpace.md),
                  TextFormField(
                      controller: _title,
                      decoration: const InputDecoration(labelText: 'Job title'),
                      validator: (v) =>
                          (v ?? '').trim().length < 2 ? 'Required' : null),
                  const SizedBox(height: FnSpace.md),
                  TextFormField(
                      controller: _salary,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration:
                          const InputDecoration(labelText: 'Monthly salary'),
                      validator: (v) => Validators.amount(v, allowZero: true)),
                  const SizedBox(height: FnSpace.xl),
                  FilledButton(
                      onPressed: _busy ? null : _save,
                      child: Text(_busy ? 'Saving…' : 'Create staff account')),
                ]),
          ),
        ),
      );
}

/// Owner view of one staff member: edit details, status, and fine-grained permissions.
class _StaffDetail extends ConsumerStatefulWidget {
  const _StaffDetail({required this.staff});

  final Json staff;

  @override
  ConsumerState<_StaffDetail> createState() => _StaffDetailState();
}

class _StaffDetailState extends ConsumerState<_StaffDetail> {
  final _form = GlobalKey<FormState>();
  late final _name =
      TextEditingController(text: '${widget.staff['full_name'] ?? ''}');
  late final _title =
      TextEditingController(text: '${widget.staff['job_title'] ?? ''}');
  late final _salary =
      TextEditingController(text: '${widget.staff['monthly_salary'] ?? '0'}');
  late final _address =
      TextEditingController(text: '${widget.staff['address'] ?? ''}');
  late final _emergency =
      TextEditingController(text: '${widget.staff['emergency_contact'] ?? ''}');
  late final Set<String> _perms =
      Set<String>.from(widget.staff['permissions'] as List);
  late String _status = widget.staff['employment_status'] as String;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _title, _salary, _address, _emergency]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    final id = widget.staff['id'];
    final ok = await runAction(context, () async {
      final patch = <String, dynamic>{
        'full_name': _name.text.trim(),
        'job_title': _title.text.trim(),
        'monthly_salary': _salary.text.trim(),
        'address': _address.text.trim().isEmpty ? null : _address.text.trim(),
        'emergency_contact':
            _emergency.text.trim().isEmpty ? null : _emergency.text.trim(),
        'employment_status': _status,
      };
      await api.patch<Json>('/staff/$id', body: patch);
      await api.put<Json>('/staff/$id/permissions',
          body: {'permissions': _perms.toList()});
      return true;
    }, success: 'Staff updated');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok == true) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(permissionCatalogProvider);
    final t = Theme.of(context).textTheme;
    final s = widget.staff;
    final statusHelp = switch (_status) {
      'on_leave' =>
        'Temporarily away (vacation / sick leave). Still keeps their app access and history.',
      'exited' =>
        'No longer works at your gym. App access is removed immediately; past records and payroll are kept.',
      _ =>
        'Currently working at your gym with the permissions enabled below.',
    };
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Column(children: [
        Expanded(
          child: Form(
            key: _form,
            child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: FnSpace.xl),
                children: [
                  Text(s['full_name'] as String, style: t.titleLarge),
                  Text('${s['phone'] ?? ''}${s['email'] != null ? ' · ${s['email']}' : ''}',
                      style: t.bodySmall),
                  const SectionHeader('Staff details'),
                  TextFormField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Full name'),
                    validator: (v) => Validators.required(v, 'Name'),
                  ),
                  const SizedBox(height: FnSpace.sm),
                  TextFormField(
                    controller: _title,
                    decoration: const InputDecoration(labelText: 'Job title'),
                    validator: (v) =>
                        (v ?? '').trim().length < 2 ? 'Required' : null,
                  ),
                  const SizedBox(height: FnSpace.sm),
                  TextFormField(
                    controller: _salary,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'Monthly salary'),
                    validator: (v) => Validators.amount(v, allowZero: true),
                  ),
                  const SizedBox(height: FnSpace.sm),
                  TextFormField(
                    controller: _address,
                    decoration:
                        const InputDecoration(labelText: 'Address (optional)'),
                    maxLines: 2,
                  ),
                  const SizedBox(height: FnSpace.sm),
                  TextFormField(
                    controller: _emergency,
                    decoration: const InputDecoration(
                        labelText: 'Emergency contact (optional)'),
                  ),
                  const SectionHeader('Employment status'),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'active', label: Text('Active')),
                      ButtonSegment(value: 'on_leave', label: Text('On leave')),
                      ButtonSegment(value: 'exited', label: Text('Exited')),
                    ],
                    selected: {_status},
                    onSelectionChanged: (v) =>
                        setState(() => _status = v.first),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: FnSpace.sm),
                    child: Text(statusHelp, style: t.bodySmall),
                  ),
                  const SizedBox(height: FnSpace.md),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.lock_reset_outlined, size: 18),
                    label: const Text('Reset staff password'),
                    onPressed: () => showResetPasswordDialog(
                      context,
                      ref,
                      endpoint: '/staff/${s['id']}/reset-password',
                      personName: '${s['full_name']}',
                      loginHint: '${s['phone'] ?? s['email'] ?? ''}',
                    ),
                  ),
                  const SectionHeader('Permissions'),
                  Text(
                    'Turn on only the screens and actions this staff member is allowed to use in the app.',
                    style: t.bodySmall,
                  ),
                  AsyncView<List<Json>>(
                  value: catalog,
                  onRetry: () => ref.invalidate(permissionCatalogProvider),
                  builder: (list) {
                    final byCat = <String, List<Json>>{};
                    for (final p in list) {
                      byCat
                          .putIfAbsent(p['category'] as String, () => [])
                          .add(p);
                    }
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final e in byCat.entries) ...[
                            Padding(
                              padding: const EdgeInsets.only(
                                  top: FnSpace.md, bottom: FnSpace.xs),
                              child:
                                  Text(titleCase(e.key), style: t.titleSmall),
                            ),
                            for (final p in e.value)
                              CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: _perms.contains(p['code']),
                                title: Text(p['description'] as String),
                                onChanged: (v) => setState(() => v!
                                    ? _perms.add(p['code'] as String)
                                    : _perms.remove(p['code'])),
                              ),
                          ],
                        ]);
                  },
                ),
              ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(FnSpace.lg),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save changes')),
          ),
        ),
      ]),
    );
  }
}

/// Shared owner/staff dialog to set a new password or generate a one-time temporary password.
/// Existing passwords are never readable (Argon2id hashed server-side).
Future<void> showResetPasswordDialog(
  BuildContext context,
  WidgetRef ref, {
  required String endpoint,
  required String personName,
  required String loginHint,
}) async {
  final pwCtrl = TextEditingController();
  bool autoGen = true;
  bool mustChange = true;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: Text('Reset password · $personName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Current passwords are encrypted and cannot be viewed. Set a new password below — all active devices for this account will be signed out.',
              style: TextStyle(fontSize: 12.5, color: FnColors.muted),
            ),
            const SizedBox(height: FnSpace.md),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: autoGen,
              onChanged: (v) => set(() => autoGen = v),
              title: const Text('Auto-generate password'),
            ),
            if (!autoGen) ...[
              const SizedBox(height: FnSpace.xs),
              TextField(
                controller: pwCtrl,
                decoration: const InputDecoration(
                  labelText: 'New password',
                  helperText: 'Min 8 characters with letters and numbers',
                ),
              ),
            ],
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: mustChange,
              onChanged: (v) => set(() => mustChange = v),
              title: const Text('Require change on next login'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Reset password'),
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) {
    pwCtrl.dispose();
    return;
  }
  final body = <String, dynamic>{
    'must_change_password': mustChange,
    if (!autoGen && pwCtrl.text.trim().isNotEmpty)
      'new_password': pwCtrl.text.trim(),
  };
  pwCtrl.dispose();
  final res = await runAction(
    context,
    () => ref.read(apiProvider).post<Json>(endpoint, body: body),
  );
  if (res == null || !context.mounted) return;
  final tempPw = '${res['temporary_password']}';
  final login = '${res['login'] ?? loginHint}';
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (d) => AlertDialog(
      title: const Text('Password updated'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
              'Share these login details with the user. This password is shown only once.'),
          const SizedBox(height: FnSpace.md),
          SelectableText(
            'Login: $login\nPassword: $tempPw',
            style: const TextStyle(
                fontFamily: 'monospace', fontWeight: FontWeight.w600),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(
              ClipboardData(text: 'Login: $login\nPassword: $tempPw')),
          child: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(d),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

class _LeaveTab extends ConsumerWidget {
  const _LeaveTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leaves = ref.watch(leavesProvider);
    final staff = ref.watch(staffListProvider).valueOrNull ?? const [];
    final names = {for (final s in staff) s['id']: s['full_name']};
    final t = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: () => ref.refresh(leavesProvider.future),
      child: AsyncView<List<Json>>(
        value: leaves,
        onRetry: () => ref.invalidate(leavesProvider),
        isEmpty: (l) => l.isEmpty,
        empty: const EmptyState(
            icon: Icons.beach_access_outlined, title: 'No leave requests'),
        builder: (list) => ListView.separated(
          padding: const EdgeInsets.all(FnSpace.lg),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
          itemBuilder: (_, i) {
            final l = list[i];
            Future<void> decide(String status) async {
              await runAction(
                  context,
                  () => ref.read(apiProvider).post<Json>(
                      '/staff/leaves/${l['id']}/decision',
                      body: {'status': status}),
                  success: 'Leave $status');
              ref.invalidate(leavesProvider);
            }

            return Card(
              child: Padding(
                padding: const EdgeInsets.all(FnSpace.lg),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text('${names[l['staff_id']] ?? 'Staff'}',
                                style: t.titleSmall)),
                        StatusBadge(l['status'] as String),
                      ]),
                      Text(
                          '${titleCase(l['leave_type'] as String)} · ${dateLabel(l['start_date'])} – ${dateLabel(l['end_date'])}',
                          style: t.bodySmall),
                      if (l['reason'] != null)
                        Text(l['reason'] as String, style: t.bodySmall),
                      if (l['status'] == 'pending')
                        Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                  onPressed: () => decide('rejected'),
                                  child: const Text('Reject')),
                              FilledButton(
                                  onPressed: () => decide('approved'),
                                  child: const Text('Approve')),
                            ]),
                    ]),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PayrollTab extends ConsumerStatefulWidget {
  const _PayrollTab();

  @override
  ConsumerState<_PayrollTab> createState() => _PayrollTabState();
}

class _PayrollTabState extends ConsumerState<_PayrollTab> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  String get _key => DateFormat('yyyy-MM').format(_month);

  Future<void> _generate(List<Json> staff, List<Json> existing) async {
    final done = existing.map((p) => p['staff_id']).toSet();
    final todo = staff
        .where((s) =>
            !done.contains(s['id']) && s['employment_status'] != 'exited')
        .toList();
    if (todo.isEmpty) {
      showSuccess(context, 'Payroll already prepared for everyone this month');
      return;
    }
    final ok = await confirmAction(context,
        title: 'Prepare payroll',
        message:
            'Create $_key payroll entries for ${todo.length} staff at their monthly salary? You can add incentives later by preparing entries individually.',
        confirmLabel: 'Prepare');
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider);
    await runAction(context, () async {
      for (final s in todo) {
        await api.post<Json>('/staff/payroll',
            body: {'staff_id': s['id'], 'period_month': _key});
      }
    }, success: 'Payroll prepared');
    ref.invalidate(payrollProvider(_key));
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    final rows = ref.watch(payrollProvider(_key));
    final staff = ref.watch(staffListProvider).valueOrNull ?? const [];
    final names = {for (final s in staff) s['id']: s['full_name']};
    final t = Theme.of(context).textTheme;
    return Column(children: [
      Row(children: [
        IconButton(
            onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month - 1)),
            icon: const Icon(Icons.chevron_left)),
        Expanded(
            child: Text(DateFormat('MMMM yyyy').format(_month),
                textAlign: TextAlign.center, style: t.titleSmall)),
        IconButton(
            onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month + 1)),
            icon: const Icon(Icons.chevron_right)),
      ]),
      Expanded(
        child: AsyncView<List<Json>>(
          value: rows,
          onRetry: () => ref.invalidate(payrollProvider(_key)),
          builder: (list) => ListView(
              padding: const EdgeInsets.fromLTRB(FnSpace.lg, 0, FnSpace.lg, 96),
              children: [
                if (ws.writeAllowed)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.playlist_add, size: 18),
                    label: const Text('Prepare payroll for this month'),
                    onPressed: () => _generate(staff, list),
                  ),
                const SizedBox(height: FnSpace.md),
                if (list.isEmpty)
                  const EmptyState(
                      icon: Icons.account_balance_outlined,
                      title: 'No payroll for this month')
                else
                  ListCard(children: [
                    for (final p in list)
                      ListTile(
                        title: Text('${names[p['staff_id']] ?? 'Staff'}'),
                        subtitle: Text(
                          'Base ${money(p['base_salary'], currency: ws.currency)} + ${money(p['incentives'], currency: ws.currency)}'
                          ' − ${money(p['deductions'], currency: ws.currency)}',
                          style: t.bodySmall,
                        ),
                        trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                  money(p['net_amount'], currency: ws.currency),
                                  style: t.titleSmall),
                              if (p['status'] == 'paid')
                                const StatusBadge('paid')
                              else if (ws.writeAllowed)
                                GestureDetector(
                                  onTap: () async {
                                    final method =
                                        await showModalBottomSheet<String>(
                                      context: context,
                                      builder: (c) => SafeArea(
                                        child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              for (final (v, l)
                                                  in paymentMethods)
                                                ListTile(
                                                    title: Text('Paid by $l'),
                                                    onTap: () =>
                                                        Navigator.pop(c, v)),
                                            ]),
                                      ),
                                    );
                                    if (method == null || !context.mounted)
                                      return;
                                    await runAction(
                                        context,
                                        () => ref.read(apiProvider).post<Json>(
                                            '/staff/payroll/${p['id']}/pay',
                                            body: {'payment_method': method}),
                                        success: 'Marked as paid');
                                    ref.invalidate(payrollProvider(_key));
                                  },
                                  child: Text('Mark paid',
                                      style: t.bodySmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: FnColors.ink)),
                                ),
                            ]),
                      ),
                  ]),
              ]),
        ),
      ),
    ]);
  }
}
