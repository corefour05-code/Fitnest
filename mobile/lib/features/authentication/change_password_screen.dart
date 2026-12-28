import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/routing/router.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import 'auth_layout.dart';
import 'session.dart';

/// Required on first sign-in with a temporary password; also available from the profile.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiProvider).post<Json>('/auth/password/change',
          body: {'current_password': _current.text, 'new_password': _new.text});
      await ref.read(sessionProvider.notifier).refreshMe();
      if (!mounted) return;
      showSuccess(context, 'Password changed');
      context.go(homeFor(ref.read(sessionProvider).me!));
    } on ApiException catch (e) {
      setState(() => _error = e.fields.values.firstOrNull ?? e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final forced = ref.watch(sessionProvider).me?.mustChangePassword ?? false;
    return AuthLayout(
      showBack: !forced,
      title: forced ? 'Set your password' : 'Change password',
      subtitle: forced
          ? 'You signed in with a temporary password. Choose a new one to continue.'
          : null,
      child: Form(
        key: _form,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error != null) InlineError(_error!),
          TextFormField(
            controller: _current,
            obscureText: true,
            decoration: InputDecoration(
                labelText: forced ? 'Temporary password' : 'Current password'),
            validator: (v) => Validators.required(v, 'Current password'),
          ),
          const SizedBox(height: FnSpace.md),
          TextFormField(
            controller: _new,
            obscureText: true,
            decoration: const InputDecoration(
                labelText: 'New password',
                helperText: 'At least 8 characters with letters and numbers'),
            validator: Validators.password,
          ),
          const SizedBox(height: FnSpace.md),
          TextFormField(
            controller: _confirm,
            obscureText: true,
            decoration:
                const InputDecoration(labelText: 'Confirm new password'),
            validator: (v) => v == _new.text ? null : 'Passwords do not match',
          ),
          const SizedBox(height: FnSpace.xl),
          FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy ? 'Saving…' : 'Save password')),
          if (forced) ...[
            const SizedBox(height: FnSpace.md),
            TextButton(
                onPressed: () => ref.read(sessionProvider.notifier).logout(),
                child: const Text('Sign out')),
          ],
        ]),
      ),
    );
  }
}
