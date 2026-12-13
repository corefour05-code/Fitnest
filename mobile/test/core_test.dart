import 'package:dio/dio.dart';
import 'package:fitnest/core/network/api_exception.dart';
import 'package:fitnest/core/routing/router.dart';
import 'package:fitnest/core/utils/format.dart';
import 'package:fitnest/features/authentication/session.dart';
import 'package:fitnest/features/common/module_grid.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> meJson({String home = 'owner', String role = 'owner', List<String> perms = const []}) => {
      'user': {'id': 'u1', 'full_name': 'Asha Rao', 'email': null, 'phone': '+919845012345', 'must_change_password': false},
      'workspaces': [
        {'id': 'w1', 'gym_id': 'g1', 'gym_name': 'Forge Fitness', 'role': role, 'gym_logo_url': null},
      ],
      'active_workspace': {
        'id': 'w1',
        'gym_id': 'g1',
        'gym_name': 'Forge Fitness',
        'role': role,
        'permissions': perms,
        'subscription_status': 'trial',
        'write_allowed': true,
        'onboarding_completed': true,
        'currency': 'INR',
      },
      'home': home,
    };

void main() {
  group('format', () {
    test('money formats decimal strings without float drift', () {
      expect(money('1500.00'), '₹1,500');
      expect(money('1499.50'), '₹1,499.50');
      expect(money(null), '—');
    });

    test('titleCase and initials', () {
      expect(titleCase('half_yearly'), 'Half Yearly');
      expect(initials('Asha Rao'), 'AR');
      expect(initials(''), '?');
    });
  });

  group('validators mirror server rules', () {
    test('password needs 8+ chars with letters and digits', () {
      expect(Validators.password('short1'), isNotNull);
      expect(Validators.password('onlyletters'), isNotNull);
      expect(Validators.password('letters123'), isNull);
    });

    test('phone', () {
      expect(Validators.phone('+91 98450 12345'), isNull);
      expect(Validators.phone('12'), isNotNull);
    });

    test('amount', () {
      expect(Validators.amount('0'), isNotNull);
      expect(Validators.amount('0', allowZero: true), isNull);
      expect(Validators.amount('10.555'), isNotNull);
      expect(Validators.amount('999.50'), isNull);
    });
  });

  group('ApiException', () {
    test('parses the backend error envelope and field errors', () {
      final e = ApiException.fromDio(DioException(
        requestOptions: RequestOptions(path: '/members'),
        response: Response(
          requestOptions: RequestOptions(path: '/members'),
          statusCode: 422,
          data: {
            'error': {
              'code': 'validation_error',
              'message': 'Invalid input',
              'details': {
                'fields': [
                  {'field': 'phone', 'message': 'Value error, Enter a valid phone number'},
                ],
              },
            },
          },
        ),
      ));
      expect(e.status, 422);
      expect(e.code, 'validation_error');
      expect(e.fields['phone'], 'Enter a valid phone number');
    });

    test('network failures are identified', () {
      final e = ApiException.fromDio(DioException(requestOptions: RequestOptions(path: '/x')));
      expect(e.isNetwork, isTrue);
    });

    test('read-only workspace is identified', () {
      final e = ApiException.fromDio(DioException(
        requestOptions: RequestOptions(path: '/x'),
        response: Response(requestOptions: RequestOptions(path: '/x'), statusCode: 402, data: {
          'error': {'code': 'subscription_inactive', 'message': 'Read only'},
        }),
      ));
      expect(e.isReadOnly, isTrue);
    });
  });

  group('server-decided routing', () {
    test('home comes from the backend, never from a client choice', () {
      expect(homeFor(Me.fromJson(meJson(home: 'owner'))), '/owner');
      expect(homeFor(Me.fromJson(meJson(home: 'staff', role: 'staff'))), '/staff');
      expect(homeFor(Me.fromJson(meJson(home: 'member', role: 'member'))), '/member');
      expect(homeFor(Me.fromJson(meJson(home: 'select_workspace'))), '/workspaces');
      expect(homeFor(Me.fromJson(meJson(home: 'admin'))), '/no-access');
    });
  });

  group('permission-filtered modules', () {
    test('owner sees every module', () {
      final ws = Me.fromJson(meJson()).active!;
      expect(visibleModules(ws).length, managementModules.length);
    });

    test('staff see only granted modules', () {
      final ws = Me.fromJson(meJson(role: 'staff', home: 'staff', perms: ['attendance.view', 'enquiries.manage'])).active!;
      expect(visibleModules(ws).map((m) => m.route), ['/manage/attendance', '/manage/enquiries']);
      expect(ws.can('payments.view'), isFalse);
    });

    test('members have no management modules', () {
      final ws = Me.fromJson(meJson(role: 'member', home: 'member')).active!;
      expect(visibleModules(ws), isEmpty);
    });
  });
}
