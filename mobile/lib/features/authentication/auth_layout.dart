import 'package:flutter/material.dart';

import '../../core/config/env.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/widgets.dart';

/// Charcoal brand header with a light form sheet below — shared by all auth screens.
class AuthLayout extends StatelessWidget {
  const AuthLayout(
      {super.key,
      required this.title,
      this.subtitle,
      required this.child,
      this.showBack = false});

  final String title;
  final String? subtitle;
  final Widget child;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: FnColors.ink,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                FnSpace.xl, FnSpace.lg, FnSpace.xl, FnSpace.xl),
            child: Row(children: [
              if (showBack)
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back, color: FnColors.white),
                  tooltip: 'Back',
                ),
              const FnWordmark(name: Env.appName, light: true),
            ]),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(FnRadius.lg + 4)),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                    FnSpace.xl, FnSpace.xxl, FnSpace.xl, FnSpace.xl),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(title, style: t.headlineMedium),
                          if (subtitle != null) ...[
                            const SizedBox(height: FnSpace.sm),
                            Text(subtitle!,
                                style: t.bodyMedium
                                    ?.copyWith(color: FnColors.muted)),
                          ],
                          const SizedBox(height: FnSpace.xl),
                          child,
                        ]),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class InlineError extends StatelessWidget {
  const InlineError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(FnSpace.md),
        margin: const EdgeInsets.only(bottom: FnSpace.lg),
        decoration: BoxDecoration(
          color: FnColors.danger.withValues(alpha: 0.06),
          border: Border.all(color: FnColors.danger.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(FnRadius.sm),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.error_outline, size: 18, color: FnColors.danger),
          const SizedBox(width: FnSpace.sm),
          Expanded(
              child: Text(message,
                  style:
                      const TextStyle(color: FnColors.danger, fontSize: 13))),
        ]),
      );
}
