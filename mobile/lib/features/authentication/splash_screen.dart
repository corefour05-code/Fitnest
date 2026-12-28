import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/env.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/brand.dart';
import 'session.dart';

/// Restores the session; the router then sends the user to the dashboard the backend chose.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  bool _slow = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Short head start so the brand animation is seen; the session check itself usually takes longer.
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) ref.read(sessionProvider.notifier).bootstrap();
    });
    // The server may be waking up; tell the user instead of looking frozen.
    _timer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: FnColors.ink,
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const AnimatedBrand(name: Env.appName),
            const SizedBox(height: FnSpace.xxl),
            AnimatedOpacity(
              opacity: _slow ? 1 : 0,
              duration: const Duration(milliseconds: 300),
              child: Column(children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: FnColors.lime),
                ),
                const SizedBox(height: FnSpace.md),
                Text('Connecting to the server…',
                    style: TextStyle(
                        color: FnColors.white.withValues(alpha: 0.7),
                        fontSize: 13)),
              ]),
            ),
          ]),
        ),
      );
}
