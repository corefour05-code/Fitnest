import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import 'auth_layout.dart';

/// Account recovery: request a 6-digit code, then set a new password.
/// Responses never reveal whether an account exists.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _id = TextEditingController();
  final _code = TextEditingController();
  final _pw = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _id.dispose();
    _code.dispose();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ref.read(apiProvider);
    try {
      if (!_codeSent) {
        final r = await api.post<Json>('/auth/password/forgot',
            body: {'identifier': _id.text.trim()}, auth: false);
        setState(() {
          _codeSent = true;
          _info = r['message'] as String;
        });
      } else {
        await api.post<Json>('/auth/password/reset',
            body: {
              'identifier': _id.text.trim(),
              'code': _code.text.trim(),
              'new_password': _pw.text
            },
            auth: false);
        if (!mounted) return;
        showSuccess(context, 'Password updated. Please sign in.');
        context.go('/login');
      }
    } on ApiException catch (e) {
      setState(() => _error = e.fields.values.firstOrNull ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthLayout(
      showBack: true,
      title: _codeSent ? 'Enter your code' : 'Reset password',
      subtitle: _codeSent
          ? _info
          : 'We will send a 6-digit code to the email or phone on your account.',
      child: Form(
        key: _form,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error != null) InlineError(_error!),
          TextFormField(
            controller: _id,
            enabled: !_codeSent,
            decoration:
                const InputDecoration(labelText: 'Email or mobile number'),
            validator: (v) => Validators.required(v, 'Email or mobile number'),
          ),
          if (_codeSent) ...[
            const SizedBox(height: FnSpace.md),
            TextFormField(
              controller: _code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: const InputDecoration(
                  labelText: '6-digit code', counterText: ''),
              validator: (v) => RegExp(r'^\d{6}$').hasMatch(v ?? '')
                  ? null
                  : 'Enter the 6-digit code',
            ),
            const SizedBox(height: FnSpace.md),
            TextFormField(
              controller: _pw,
              obscureText: true,
              decoration: const InputDecoration(
                  labelText: 'New password',
                  helperText: 'At least 8 characters with letters and numbers'),
              validator: Validators.password,
            ),
          ],
          const SizedBox(height: FnSpace.xl),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy
                ? 'Please wait…'
                : (_codeSent ? 'Update password' : 'Send code')),
          ),
        ]),
      ),
    );
  }
}
