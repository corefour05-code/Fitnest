import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/widgets.dart';
import '../members/members_list_screen.dart';
import 'gym_providers.dart';

/// Search-and-pick a member of the current gym. Returns the member JSON.
Future<Json?> pickMember(BuildContext context,
    {String title = 'Select member'}) {
  return showModalBottomSheet<Json>(
    context: context,
    isScrollControlled: true,
    builder: (_) => FractionallySizedBox(
        heightFactor: 0.85, child: _MemberPicker(title: title)),
  );
}

class _MemberPicker extends ConsumerStatefulWidget {
  const _MemberPicker({required this.title});

  final String title;

  @override
  ConsumerState<_MemberPicker> createState() => _MemberPickerState();
}

class _MemberPickerState extends ConsumerState<_MemberPicker> {
  String _q = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(memberSearchProvider(_q));
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: FnSpace.lg),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: FnSpace.md),
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 20),
                  hintText: 'Name, phone or member ID'),
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 300),
                    () => setState(() => _q = v.trim()));
              },
            ),
          ]),
        ),
        const SizedBox(height: FnSpace.md),
        Expanded(
          child: AsyncView<List<Json>>(
            value: results,
            onRetry: () => ref.invalidate(memberSearchProvider(_q)),
            isEmpty: (l) => l.isEmpty,
            empty: const EmptyState(
                icon: Icons.person_search_outlined, title: 'No members found'),
            builder: (list) => ListView.separated(
              padding: const EdgeInsets.fromLTRB(
                  FnSpace.lg, 0, FnSpace.lg, FnSpace.xl),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: FnSpace.sm),
              itemBuilder: (_, i) => MemberTile(
                  member: list[i],
                  onTap: () => Navigator.pop(context, list[i])),
            ),
          ),
        ),
      ]),
    );
  }
}
