import 'package:fitnest/core/network/api_exception.dart';
import 'package:fitnest/core/widgets/widgets.dart';
import 'package:fitnest/features/authentication/session.dart';
import 'package:fitnest/features/common/module_grid.dart';
import 'package:fitnest/features/reports/reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ActiveWorkspace ws({String role = 'owner', List<String> features = const [], bool trainer = false}) => Me.fromJson({
      'user': {'id': 'u1', 'full_name': 'Asha Rao', 'email': null, 'phone': '+919845012345', 'must_change_password': false},
      'workspaces': [
        {'id': 'w1', 'gym_id': 'g1', 'gym_name': 'Forge Fitness', 'role': role, 'gym_logo_url': null},
      ],
      'active_workspace': {
        'id': 'w1',
        'gym_id': 'g1',
        'gym_name': 'Forge Fitness',
        'role': role,
        'permissions': const <String>[],
        'subscription_status': 'active',
        'write_allowed': true,
        'onboarding_completed': true,
        'currency': 'INR',
        'plan_code': 'basic',
        'plan_name': 'Basic',
        'features': features,
        'is_trainer': trainer,
      },
      'home': role,
    }).active!;

void main() {
  test('workspace exposes plan features from the server', () {
    final basic = ws();
    expect(basic.hasFeature('workouts'), isFalse);
    expect(basic.planName, 'Basic');
    final std = ws(features: ['workouts', 'expenses', 'advanced_reports', 'ai_assistant']);
    expect(std.hasFeature('workouts'), isTrue);
    expect(std.hasFeature('ai_voice'), isFalse);
  });

  test('reports follow the server plan rules', () {
    final basic = ws();
    expect(reportInPlan(basic, 'collections'), isTrue);
    expect(reportInPlan(basic, 'attendance'), isTrue);
    expect(reportInPlan(basic, 'revenue'), isFalse);
    expect(reportInPlan(basic, 'profit'), isFalse);
    final exp = ws(features: ['expenses']);
    expect(reportInPlan(exp, 'profit'), isTrue);
    expect(reportInPlan(exp, 'revenue'), isFalse);
  });

  test('owners who train members get My clients; others do not', () {
    expect(visibleModules(ws(trainer: true)).first.route, '/trainer/clients');
    expect(visibleModules(ws()).any((m) => m.route == '/trainer/clients'), isFalse);
    expect(visibleModules(ws(role: 'staff', trainer: true)).any((m) => m.route == '/trainer/clients'), isFalse);
  });

  test('premium-only features are labelled Premium', () {
    expect(planFor('ai_voice'), 'Premium');
    expect(planFor('payroll'), 'Premium');
    expect(planFor('workouts'), 'Standard');
  });

  testWidgets('a feature-not-in-plan error shows the upgrade card, not a failure', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ErrorState(
          error: ApiException('Expenses is not included in the Basic plan.', code: 'feature_not_in_plan', status: 403),
        ),
      ),
    ));
    expect(find.text('Upgrade your plan'), findsOneWidget);
    expect(find.text('Something went wrong'), findsNothing);
  });
}
