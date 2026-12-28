import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/api_exception.dart';
import '../theme/tokens.dart';
import 'brand.dart';
import '../utils/format.dart';

export 'brand.dart' show FnLogo;

// ---------------------------------------------------------------- async states
/// Renders loading / error / empty / data consistently for every screen.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.isEmpty,
    this.empty,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;
  final bool Function(T data)? isEmpty;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(error: e, onRetry: onRetry),
      data: (d) => (isEmpty?.call(d) ?? false)
          ? (empty ?? const EmptyState(title: 'Nothing here yet'))
          : builder(d),
    );
  }
}

class LoadingState extends StatelessWidget {
  const LoadingState({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(FnSpace.xxl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2)),
            if (label != null) ...[
              const SizedBox(height: FnSpace.md),
              Text(label!, style: Theme.of(context).textTheme.bodySmall)
            ],
          ]),
        ),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState(
      {super.key,
      required this.title,
      this.body,
      this.icon = Icons.inbox_outlined,
      this.action});

  final String title;
  final String? body;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(FnSpace.xxl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 32, color: FnColors.muted),
          const SizedBox(height: FnSpace.md),
          Text(title, style: t.titleMedium, textAlign: TextAlign.center),
          if (body != null) ...[
            const SizedBox(height: FnSpace.xs),
            Text(body!, style: t.bodySmall, textAlign: TextAlign.center),
          ],
          if (action != null) ...[const SizedBox(height: FnSpace.lg), action!],
        ]),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final e = error is ApiException ? error as ApiException : null;
    if (e?.code == 'feature_not_in_plan') {
      return LockedFeature(
          title: 'Not in your plan',
          planNeeded: 'a higher',
          description: e!.message);
    }
    return EmptyState(
      icon: e?.isNetwork == true
          ? Icons.cloud_off_outlined
          : (e?.isForbidden == true ? Icons.lock_outline : Icons.error_outline),
      title: e?.isNetwork == true
          ? 'You are offline'
          : (e?.isForbidden == true
              ? 'Access restricted'
              : 'Something went wrong'),
      body: e?.message ?? 'Please try again.',
      action: onRetry == null
          ? null
          : OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
    );
  }
}

// ---------------------------------------------------------------- feedback
void showSuccess(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

void showError(BuildContext context, Object error) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        backgroundColor: FnColors.danger,
        content: Text(error is ApiException
            ? error.message
            : 'Something went wrong. Please try again.'),
      ));

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel')),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: FnColors.danger)
              : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Runs an async write with a busy flag, success message and error snackbar.
Future<T?> runAction<T>(BuildContext context, Future<T> Function() action,
    {String? success}) async {
  try {
    final r = await action();
    if (context.mounted && success != null) showSuccess(context, success);
    return r;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return null;
  }
}

// ---------------------------------------------------------------- layout pieces
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: FnSpace.xl, bottom: FnSpace.sm),
        child: Row(children: [
          Expanded(
              child: Text(title.toUpperCase(),
                  style: Theme.of(context).textTheme.labelSmall)),
          if (action != null)
            GestureDetector(
              onTap: onAction,
              child: Text(action!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface)),
            ),
        ]),
      );
}

class StatCard extends StatelessWidget {
  const StatCard(
      {super.key,
      required this.label,
      required this.value,
      this.caption,
      this.icon,
      this.onTap,
      this.tone,
      this.accent});

  /// Icon colour when the value itself is neutral.
  final Color? accent;
  final String label;
  final String value;
  final String? caption;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: InkWell(
        borderRadius: FnRadius.card,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(FnSpace.lg),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                  child: Text(label,
                      style: t.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis)),
              if (icon != null)
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: (tone ?? accent ?? FnColors.ink)
                        .withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(FnRadius.sm),
                  ),
                  child: Icon(icon,
                      size: 16, color: tone ?? accent ?? FnColors.ink),
                ),
            ]),
            const SizedBox(height: FnSpace.sm),
            Text(value,
                style: t.headlineSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: tone),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            if (caption != null) ...[
              const SizedBox(height: 2),
              Text(caption!,
                  style: t.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ],
          ]),
        ),
      ),
    );
  }
}

class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 700 ? 4 : 2;
        final w = (c.maxWidth - (cols - 1) * FnSpace.md) / cols;
        return Wrap(
          spacing: FnSpace.md,
          runSpacing: FnSpace.md,
          children: [
            for (final child in children) SizedBox(width: w, child: child)
          ],
        );
      });
}

const _statusColors = <String, (Color, Color)>{
  'active': (Color(0x1A2F8A57), FnColors.success),
  'completed': (Color(0x1A2F8A57), FnColors.success),
  'paid': (Color(0x1A2F8A57), FnColors.success),
  'converted': (Color(0x1A2F8A57), FnColors.success),
  'present': (Color(0x1A2F8A57), FnColors.success),
  'approved': (Color(0x1A2F8A57), FnColors.success),
  'trial': (FnColors.lime50, FnColors.ink),
  'frozen': (Color(0x1AB7791F), FnColors.warning),
  'pending': (Color(0x1AB7791F), FnColors.warning),
  'follow_up': (Color(0x1AB7791F), FnColors.warning),
  'past_due': (Color(0x1AB7791F), FnColors.warning),
  'on_leave': (Color(0x1AB7791F), FnColors.warning),
  'expired': (Color(0x1AC2413A), FnColors.danger),
  'reversed': (Color(0x1AC2413A), FnColors.danger),
  'suspended': (Color(0x1AC2413A), FnColors.danger),
  'absent': (Color(0x1AC2413A), FnColors.danger),
  'rejected': (Color(0x1AC2413A), FnColors.danger),
};

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key, this.label});

  final String status;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _statusColors[status] ?? (FnColors.paper, FnColors.muted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(
          label ?? titleCase(status == 'none' ? 'no membership' : status),
          style:
              TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 40});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: FnColors.ink,
            borderRadius: BorderRadius.circular(FnRadius.sm)),
        child: Text(initials(name),
            style: TextStyle(
                color: FnColors.lime,
                fontWeight: FontWeight.w700,
                fontSize: size * 0.36)),
      );
}

/// Grouped list container with hairline dividers.
class ListCard extends StatelessWidget {
  const ListCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            children[i]
          ],
        ]),
      );
}

class KeyValueRow extends StatelessWidget {
  const KeyValueRow(this.label, this.value, {super.key, this.valueStyle});

  final String label;
  final String value;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: FnSpace.lg, vertical: FnSpace.md),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child: Text(label, style: t.bodySmall?.copyWith(fontSize: 13))),
        const SizedBox(width: FnSpace.md),
        Flexible(
            child: Text(value,
                textAlign: TextAlign.right,
                style: valueStyle ??
                    t.bodyMedium?.copyWith(fontWeight: FontWeight.w500))),
      ]),
    );
  }
}

/// Banner shown when the gym's Fitnest subscription is inactive (read-only workspace).
class ReadOnlyBanner extends StatelessWidget {
  const ReadOnlyBanner({super.key, required this.status});

  final String? status;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: FnColors.danger.withValues(alpha: 0.08),
        padding: const EdgeInsets.symmetric(
            horizontal: FnSpace.lg, vertical: FnSpace.md),
        child: Row(children: [
          const Icon(Icons.lock_outline, size: 16, color: FnColors.danger),
          const SizedBox(width: FnSpace.sm),
          Expanded(
            child: Text(
              'Subscription ${titleCase(status ?? 'inactive').toLowerCase()}. Your data is safe; changes are disabled until it is renewed.',
              style: const TextStyle(color: FnColors.danger, fontSize: 12.5),
            ),
          ),
        ]),
      );
}

class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search, size: 20), hintText: hint),
      );
}

/// Standard padded scroll body for forms.
class FormBody extends StatelessWidget {
  const FormBody({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(
            FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl * 2),
        children: [
          for (final c in children)
            Padding(
                padding: const EdgeInsets.only(bottom: FnSpace.md), child: c),
        ],
      );
}

class FnWordmark extends StatelessWidget {
  const FnWordmark(
      {super.key, required this.name, this.light = false, this.size = 18});

  final String name;
  final bool light;
  final double size;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        FnLogo(size: size * 1.6, dark: !light),
        SizedBox(width: size * 0.5),
        Text(name,
            style: TextStyle(
                fontSize: size,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: light ? FnColors.white : FnColors.ink)),
      ]);
}

/// Dark gradient card used at the top of dashboards.
class HeroCard extends StatelessWidget {
  const HeroCard(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(FnSpace.xl)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          gradient: FnColors.heroGradient,
          borderRadius: BorderRadius.circular(FnRadius.lg),
          boxShadow: const [
            BoxShadow(
                color: Color(0x33101315), blurRadius: 24, offset: Offset(0, 10))
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(FnRadius.lg),
          child: Stack(children: [
            // Decorative lime glow in the corner
            Positioned(
              right: -60,
              top: -60,
              child: Container(
                width: 180,
                height: 180,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [
                      FnColors.lime.withValues(alpha: 0.20),
                      FnColors.lime.withValues(alpha: 0),
                    ])),
              ),
            ),
            Padding(padding: padding, child: child),
          ]),
        ),
      );
}

/// Round shortcut button with a label (quick actions on dashboards).
class QuickAction extends StatelessWidget {
  const QuickAction(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap,
      this.color = FnColors.ink});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FnRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FnSpace.sm),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(FnRadius.md),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(height: 6),
            Text(label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w600, height: 1.2)),
          ]),
        ),
      );
}

/// Shown instead of a feature the gym's Fitnest plan does not include.
class LockedFeature extends StatelessWidget {
  const LockedFeature(
      {super.key,
      required this.title,
      required this.planNeeded,
      this.description});

  final String title;
  final String planNeeded;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(FnSpace.xxl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
                color: FnColors.lime50,
                borderRadius: BorderRadius.circular(FnRadius.lg)),
            child: const Icon(Icons.workspace_premium_outlined,
                color: FnColors.ink, size: 30),
          ),
          const SizedBox(height: FnSpace.lg),
          Text(title, style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: FnSpace.xs),
          Text(description ?? 'Available on the $planNeeded plan and above.',
              style: t.bodySmall, textAlign: TextAlign.center),
          const SizedBox(height: FnSpace.lg),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
                color: FnColors.ink, borderRadius: BorderRadius.circular(20)),
            child: Text(
                planNeeded == 'a higher'
                    ? 'Upgrade your plan'
                    : 'Upgrade to $planNeeded',
                style: const TextStyle(
                    color: FnColors.lime,
                    fontWeight: FontWeight.w700,
                    fontSize: 12)),
          ),
          const SizedBox(height: FnSpace.sm),
          Text('The gym owner can upgrade from Profile, then Fitnest plan.',
              style: t.bodySmall, textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}

/// Lowest plan that includes a feature (for "Available on ..." labels).
String planFor(String feature) => switch (feature) {
      'ai_voice' || 'payroll' || 'face_attendance' => 'Premium',
      _ => 'Standard',
    };
