import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config/env.dart';
import '../core/providers.dart';
import '../core/routing/router.dart';
import '../core/theme/app_theme.dart';
import '../features/authentication/session.dart';

class FitnestApp extends ConsumerWidget {
  const FitnestApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Register for push once a person is signed in (no-op until FCM is configured).
    ref.listen<SessionState>(sessionProvider, (prev, next) {
      if (prev?.status != AuthStatus.signedIn && next.status == AuthStatus.signedIn) {
        ref.read(pushServiceProvider).registerDevice();
      }
    });

    return MaterialApp.router(
      title: Env.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.light,
      routerConfig: ref.watch(routerProvider),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en', 'IN'), Locale('en', 'US')],
      builder: (context, child) => MediaQuery(
        // Respect user font scaling but cap it so dense management screens stay usable.
        data: MediaQuery.of(context).copyWith(
          textScaler: MediaQuery.of(context).textScaler.clamp(maxScaleFactor: 1.3),
        ),
        child: child!,
      ),
    );
  }
}
