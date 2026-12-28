import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config/env.dart';
import '../core/providers.dart';
import '../core/routing/router.dart';
import '../core/theme/app_theme.dart';
import '../features/authentication/session.dart';
import '../features/common/gym_providers.dart';

/// Lets non-widget code (push handlers) show a banner.
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

class FitnestApp extends ConsumerStatefulWidget {
  const FitnestApp({super.key});

  @override
  ConsumerState<FitnestApp> createState() => _FitnestAppState();
}

class _FitnestAppState extends ConsumerState<FitnestApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(pushServiceProvider).onForegroundMessage = (title, body) {
      ref.invalidate(unreadCountProvider);
      if (title.isEmpty && body.isEmpty) return;
      rootMessengerKey.currentState?.showSnackBar(SnackBar(
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title.isNotEmpty)
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              if (body.isNotEmpty)
                Text(body, maxLines: 3, overflow: TextOverflow.ellipsis),
            ]),
        duration: const Duration(seconds: 5),
      ));
    };
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back to the app: pick up announcements and notifications that arrived meanwhile.
    if (state == AppLifecycleState.resumed &&
        ref.read(sessionProvider).status == AuthStatus.signedIn) {
      ref.invalidate(unreadCountProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Register for push once a person is signed in (no-op until FCM is configured).
    ref.listen<SessionState>(sessionProvider, (prev, next) {
      if (prev?.status != AuthStatus.signedIn &&
          next.status == AuthStatus.signedIn) {
        ref.read(pushServiceProvider).registerDevice();
      }
    });

    return MaterialApp.router(
      title: Env.appName,
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootMessengerKey,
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
          textScaler:
              MediaQuery.of(context).textScaler.clamp(maxScaleFactor: 1.3),
        ),
        child: child!,
      ),
    );
  }
}
