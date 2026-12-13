import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/env.dart';
import '../../core/widgets/widgets.dart';
import 'session.dart';

class NoAccessScreen extends ConsumerWidget {
  const NoAccessScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(sessionProvider).me;
    final isAdmin = me?.home == 'admin';
    return Scaffold(
      body: SafeArea(
        child: EmptyState(
          icon: Icons.lock_outline,
          title: isAdmin ? 'Use the web console' : 'No active gym',
          body: isAdmin
              ? 'Platform administration is available in the ${Env.appName} web console.'
              : 'Your account is not linked to an active gym. Contact your gym if you think this is a mistake.',
          action: OutlinedButton(
            onPressed: () => ref.read(sessionProvider.notifier).logout(),
            child: const Text('Sign out'),
          ),
        ),
      ),
    );
  }
}
