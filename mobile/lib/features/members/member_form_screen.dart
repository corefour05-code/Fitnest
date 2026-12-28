import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../attendance/face_kiosk_screen.dart';
import '../authentication/auth_layout.dart';
import '../authentication/session.dart';
import '../common/gym_providers.dart';
import '../payments/record_payment_sheet.dart';
import 'member_detail_screen.dart';

/// Register a member (optionally with a first membership and payment) or edit details.
class MemberFormScreen extends ConsumerStatefulWidget {
  const MemberFormScreen({super.key, this.memberId});

  final String? memberId;

  @override
  ConsumerState<MemberFormScreen> createState() => _MemberFormScreenState();
}

class _MemberFormScreenState extends ConsumerState<MemberFormScreen> {
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{
    for (final k in [
      'full_name',
      'phone',
      'email',
      'address',
      'emergency_contact_name',
      'emergency_contact_phone',
      'notes',
      'discount',
      'initial_payment',
      'payment_reference'
    ])
      k: TextEditingController(),
  };
  String? _gender;
  DateTime? _dob;
  String? _planId;
  String? _trainerId;
  String _method = 'cash';
  bool _createLogin = true;
  CapturedFace? _capturedFace;
  bool _busy = false;
  bool _loaded = false;
  String? _error;
  Map<String, String> _fieldErrors = {};

  bool get _isEdit => widget.memberId != null;

  @override
  void initState() {
    super.initState();
    _c['discount']!.text = '0';
    if (_isEdit) _load();
  }

  Future<void> _load() async {
    try {
      final d =
          await ref.read(apiProvider).get<Json>('/members/${widget.memberId}');
      final m = d['member'] as Json;
      for (final k in _c.keys) {
        if (m[k] != null) _c[k]!.text = '${m[k]}';
      }
      setState(() {
        _gender = m['gender'] as String?;
        _trainerId = m['trainer_id'] as String?;
        _dob = m['date_of_birth'] == null
            ? null
            : DateTime.parse(m['date_of_birth'] as String);
        _loaded = true;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _v(String key) =>
      _c[key]!.text.trim().isEmpty ? null : _c[key]!.text.trim();

  Future<void> _submit() async {
    setState(() => _fieldErrors = {});
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ref.read(apiProvider);
    final body = <String, dynamic>{
      'full_name': _v('full_name'),
      'phone': _v('phone'),
      'email': _v('email'),
      'gender': _gender,
      'date_of_birth': _dob == null ? null : isoDate(_dob!),
      'address': _v('address'),
      'emergency_contact_name': _v('emergency_contact_name'),
      'emergency_contact_phone': _v('emergency_contact_phone'),
      'notes': _v('notes'),
      'trainer_id': _trainerId,
    };
    try {
      if (_isEdit) {
        await api.patch<Json>('/members/${widget.memberId}', body: body);
        ref.invalidate(memberDetailProvider(widget.memberId!));
        if (!mounted) return;
        showSuccess(context, 'Member updated');
        context.pop();
        return;
      }
      final pay = _planId != null ? _v('initial_payment') : null;
      final r = await api.post<Json>('/members', body: {
        ...body,
        'create_login': _createLogin,
        'plan_id': _planId,
        'discount': _v('discount') ?? '0',
        'initial_payment': pay,
        'payment_method': pay == null ? null : _method,
        'payment_reference':
            pay == null || _method == 'cash' ? null : _v('payment_reference'),
      });
      if (!mounted) return;
      final member = r['member'] as Json;
      if (_capturedFace != null) {
        try {
          await api.post<Json>('/attendance/face/enroll', body: {
            'member_id': member['id'],
            'embedding': _capturedFace!.embedding,
            'model_version': 'mlkit_geom_v1',
            'sample_count': _capturedFace!.sampleCount,
            'consent': _capturedFace!.consent,
          });
        } on ApiException catch (e) {
          if (mounted) {
            showError(context,
                'Member saved, but face registration failed: ${e.message}. You can enroll from the member profile.');
          }
        }
      }
      if (!mounted) return;
      await _showCreated(r);
      if (mounted) context.pushReplacement('/manage/members/${member['id']}');
    } on ApiException catch (e) {
      setState(() {
        _fieldErrors = e.fields;
        _error = e.fields.isEmpty
            ? e.message
            : 'Please correct the highlighted fields.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The temporary password is returned exactly once; it is never stored on the device.
  Future<void> _showCreated(Json r) async {
    final pw = r['temporary_password'] as String?;
    final m = r['member'] as Json;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (d) => AlertDialog(
        title: const Text('Member registered'),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${m['full_name']} · ${m['member_code']}'),
              const SizedBox(height: FnSpace.md),
              if (pw != null) ...[
                const Text(
                    'Share these app sign-in details with the member. The password is shown only once and must be changed at first sign-in.'),
                const SizedBox(height: FnSpace.md),
                SelectableText('Login: ${m['phone']}\nTemporary password: $pw',
                    style: const TextStyle(
                        fontFamily: 'monospace', fontWeight: FontWeight.w600)),
              ] else if (r['login_linked_existing_account'] == true)
                const Text(
                    'This person already has an account. They can sign in with their existing password.')
              else
                const Text('App access was not enabled for this member.'),
            ]),
        actions: [
          if (pw != null)
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(
                  text: 'Login: ${m['phone']}\nTemporary password: $pw')),
              child: const Text('Copy'),
            ),
          FilledButton(
              onPressed: () => Navigator.pop(d), child: const Text('Done')),
        ],
      ),
    );
  }

  InputDecoration _dec(String label, String key, {String? helper}) =>
      InputDecoration(
          labelText: label, helperText: helper, errorText: _fieldErrors[key]);

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    final t = Theme.of(context).textTheme;
    if (_isEdit && !_loaded && _error == null) {
      return Scaffold(
          appBar: AppBar(title: const Text('Edit member')),
          body: const LoadingState());
    }
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Edit member' : 'New member')),
      body: Form(
        key: _form,
        child: FormBody(children: [
          if (_error != null) InlineError(_error!),
          TextFormField(
              controller: _c['full_name'],
              textCapitalization: TextCapitalization.words,
              decoration: _dec('Full name', 'full_name'),
              validator: (v) => Validators.required(v, 'Name')),
          TextFormField(
              controller: _c['phone'],
              keyboardType: TextInputType.phone,
              decoration: _dec('Mobile number', 'phone',
                  helper: 'Used for app sign-in'),
              validator: Validators.phone),
          TextFormField(
              controller: _c['email'],
              keyboardType: TextInputType.emailAddress,
              decoration: _dec('Email (optional)', 'email'),
              validator: Validators.optionalEmail),
          DropdownButtonFormField<String?>(
            value: _gender,
            decoration: _dec('Gender (optional)', 'gender'),
            items: const [
              DropdownMenuItem(value: null, child: Text('Not specified')),
              DropdownMenuItem(value: 'male', child: Text('Male')),
              DropdownMenuItem(value: 'female', child: Text('Female')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setState(() => _gender = v),
          ),
          InkWell(
            onTap: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                  context: context,
                  initialDate: _dob ?? DateTime(now.year - 25),
                  firstDate: DateTime(1920),
                  lastDate: now);
              if (d != null) setState(() => _dob = d);
            },
            child: InputDecorator(
              decoration: _dec('Date of birth (optional)', 'date_of_birth'),
              child: Text(_dob == null ? 'Select' : dateLabel(isoDate(_dob!))),
            ),
          ),
          TextFormField(
              controller: _c['address'],
              decoration: _dec('Address (optional)', 'address'),
              maxLines: 2),
          TextFormField(
              controller: _c['emergency_contact_name'],
              decoration:
                  _dec('Emergency contact name', 'emergency_contact_name')),
          TextFormField(
              controller: _c['emergency_contact_phone'],
              keyboardType: TextInputType.phone,
              decoration:
                  _dec('Emergency contact phone', 'emergency_contact_phone'),
              validator: Validators.optionalPhone),
          TextFormField(
              controller: _c['notes'],
              decoration: _dec('Notes (optional)', 'notes'),
              maxLines: 3),
          ref.watch(teamProvider).when(
                loading: () => const SizedBox.shrink(),
                error: (_, __) => const SizedBox.shrink(),
                data: (team) => DropdownButtonFormField<String?>(
                  value: team.any((x) => x['gym_user_id'] == _trainerId)
                      ? _trainerId
                      : null,
                  decoration: _dec('Trainer (optional)', 'trainer_id',
                      helper:
                          'The trainer sees this member under "My clients". Pick a PT plan for personal training.'),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('No trainer')),
                    for (final x in team)
                      DropdownMenuItem(
                          value: x['gym_user_id'] as String,
                          child: Text(
                              '${x['name']}${x['role'] == 'owner' ? ' (owner)' : ''}')),
                  ],
                  onChanged: (v) => setState(() => _trainerId = v),
                ),
              ),
          if (!_isEdit) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _createLogin,
              onChanged: (v) => setState(() => _createLogin = v),
              title: const Text('Enable member app access'),
              subtitle: Text(
                  'Creates a sign-in with a one-time temporary password',
                  style: t.bodySmall),
            ),
            if (ws.can('attendance.face_enroll') &&
                ws.hasFeature('face_attendance')) ...[
              const SizedBox(height: FnSpace.xs),
              Card(
                color: _capturedFace != null
                    ? FnColors.success.withValues(alpha: 0.08)
                    : FnColors.paper,
                child: ListTile(
                  leading: Icon(
                    _capturedFace != null
                        ? Icons.verified_user_outlined
                        : Icons.face_retouching_natural,
                    color: _capturedFace != null
                        ? FnColors.success
                        : FnColors.ink,
                  ),
                  title: Text(_capturedFace != null
                      ? 'Face captured (${_capturedFace!.sampleCount} angles)'
                      : 'Register face now (optional)'),
                  subtitle: Text(
                    _capturedFace != null
                        ? 'Will be saved automatically with this member.'
                        : 'Capture 3 angles for Face Kiosk attendance, or add it later.',
                    style: t.bodySmall,
                  ),
                  trailing: _capturedFace != null
                      ? IconButton(
                          tooltip: 'Remove captured face',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () =>
                              setState(() => _capturedFace = null),
                        )
                      : const Icon(Icons.chevron_right),
                  onTap: () async {
                    final label = _v('full_name') ?? 'New member';
                    final res = await Navigator.push<CapturedFace>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FaceEnrollScreen(
                          memberName: label,
                          captureOnly: true,
                        ),
                      ),
                    );
                    if (res != null && mounted) {
                      setState(() => _capturedFace = res);
                    }
                  },
                ),
              ),
              const SizedBox(height: FnSpace.xs),
            ],
            if (ws.can('memberships.manage')) ...[
              const SectionHeader('First membership (optional)'),
              ref.watch(activePlansProvider).when(
                    loading: () => const LoadingState(),
                    error: (e, _) => ErrorState(
                        error: e, onRetry: () => ref.invalidate(plansProvider)),
                    data: (plans) => DropdownButtonFormField<String?>(
                      value: _planId,
                      decoration: _dec('Plan', 'plan_id'),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('No plan yet')),
                        for (final p in plans)
                          DropdownMenuItem(
                              value: p['id'] as String,
                              child: Text(
                                  '${p['is_personal_training'] == true ? 'PT · ' : ''}${p['name']} · '
                                  '${money(p['price'], currency: ws.currency)}')),
                      ],
                      onChanged: (v) => setState(() => _planId = v),
                    ),
                  ),
              if (_planId != null) ...[
                TextFormField(
                    controller: _c['discount'],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _dec('Discount', 'discount'),
                    validator: (v) => Validators.amount(v, allowZero: true)),
                if (ws.can('payments.record')) ...[
                  TextFormField(
                    controller: _c['initial_payment'],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _dec(
                        'Payment received now (optional)', 'initial_payment',
                        helper: 'Leave empty if nothing was paid yet'),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? null
                        : Validators.amount(v),
                  ),
                  Wrap(spacing: FnSpace.sm, children: [
                    for (final (v, l) in paymentMethods.where((m) =>
                        m.$1 == 'cash' || m.$1 == 'upi' || m.$1 == 'card'))
                      ChoiceChip(
                          label: Text(l),
                          selected: _method == v,
                          onSelected: (_) => setState(() => _method = v)),
                  ]),
                  if (_method != 'cash')
                    TextFormField(
                      controller: _c['payment_reference'],
                      decoration:
                          _dec('Transaction reference', 'payment_reference'),
                      validator: (v) => _v('initial_payment') == null
                          ? null
                          : Validators.required(v, 'Reference'),
                    ),
                ],
              ],
            ],
          ],
          const SizedBox(height: FnSpace.sm),
          FilledButton(
            onPressed: _busy || !ws.writeAllowed ? null : _submit,
            child: Text(_busy
                ? 'Saving…'
                : (_isEdit ? 'Save changes' : 'Register member')),
          ),
        ]),
      ),
    );
  }
}
