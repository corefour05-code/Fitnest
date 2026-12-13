import 'package:fitnest/core/network/api_exception.dart';
import 'package:fitnest/core/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// Plain Material theme: AppTheme uses google_fonts, which would try to fetch fonts during tests.
Widget wrap(Widget child) => MaterialApp(theme: ThemeData(useMaterial3: true), home: Scaffold(body: child));

void main() {
  testWidgets('AsyncView shows loading, error with retry, empty and data states', (tester) async {
    var retried = false;
    Widget view(AsyncValue<List<int>> v) => wrap(AsyncView<List<int>>(
          value: v,
          onRetry: () => retried = true,
          isEmpty: (l) => l.isEmpty,
          empty: const EmptyState(title: 'No members yet'),
          builder: (l) => Text('count ${l.length}'),
        ));

    await tester.pumpWidget(view(const AsyncLoading()));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpWidget(view(AsyncError(ApiException('Unable to reach the server.', code: 'network_error'), StackTrace.empty)));
    expect(find.text('You are offline'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);

    await tester.pumpWidget(view(const AsyncData([])));
    expect(find.text('No members yet'), findsOneWidget);

    await tester.pumpWidget(view(const AsyncData([1, 2])));
    expect(find.text('count 2'), findsOneWidget);
  });

  testWidgets('forbidden errors are shown as restricted access', (tester) async {
    await tester.pumpWidget(wrap(ErrorState(error: ApiException('Not allowed', status: 403, code: 'forbidden'))));
    expect(find.text('Access restricted'), findsOneWidget);
  });

  testWidgets('status badge labels', (tester) async {
    await tester.pumpWidget(wrap(const Column(children: [StatusBadge('active'), StatusBadge('none'), StatusBadge('past_due')])));
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('No Membership'), findsOneWidget);
    expect(find.text('Past Due'), findsOneWidget);
  });

  testWidgets('read-only banner explains data is safe', (tester) async {
    await tester.pumpWidget(wrap(const ReadOnlyBanner(status: 'suspended')));
    expect(find.textContaining('Your data is safe'), findsOneWidget);
  });
}
