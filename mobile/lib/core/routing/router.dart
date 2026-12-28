import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/assistant/assistant_screen.dart';
import '../../features/attendance/attendance_screen.dart';
import '../../features/attendance/face_kiosk_screen.dart';
import '../../features/attendance/qr_attendance_screen.dart';
import '../../features/authentication/change_password_screen.dart';
import '../../features/authentication/forgot_password_screen.dart';
import '../../features/authentication/login_screen.dart';
import '../../features/authentication/no_access_screen.dart';
import '../../features/authentication/session.dart';
import '../../features/authentication/splash_screen.dart';
import '../../features/authentication/workspace_screen.dart';
import '../../features/enquiries/enquiries_screen.dart';
import '../../features/expenses/expenses_screen.dart';
import '../../features/member/member_shell.dart';
import '../../features/members/member_detail_screen.dart';
import '../../features/members/member_form_screen.dart';
import '../../features/memberships/plans_screen.dart';
import '../../features/notifications/notifications_screen.dart';
import '../../features/owner/owner_shell.dart';
import '../../features/payments/payments_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/reports/reports_screen.dart';
import '../../features/staff/staff_management_screen.dart';
import '../../features/staff/staff_shell.dart';
import '../../features/trainer/my_clients_screen.dart';
import '../../features/workouts/workouts_screen.dart';

/// Bridges Riverpod session changes to GoRouter's refreshListenable.
class _RouterRefresh extends ChangeNotifier {
  _RouterRefresh(Ref ref) {
    ref.listen(sessionProvider, (_, __) => notifyListeners());
  }
}

const _public = {'/login', '/forgot-password'};

/// Management routes and the permission each one needs (owner always passes).
const _managementPerms = <String, String>{
  '/manage/members': 'members.view',
  '/manage/plans': 'plans.manage',
  '/manage/payments': 'payments.view',
  '/manage/attendance': 'attendance.view',
  '/manage/enquiries': 'enquiries.manage',
  '/manage/workouts': 'workouts.manage',
  '/manage/expenses': 'expenses.view',
  '/manage/reports': 'reports.view',
  '/manage/staff': 'staff.view',
};

String homeFor(Me me) => switch (me.home) {
      'owner' => '/owner',
      'staff' => '/staff',
      'member' => '/member',
      'select_workspace' => '/workspaces',
      _ => '/no-access', // platform admins use the web console
    };

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouterRefresh(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final loc = state.matchedLocation;
      if (session.status == AuthStatus.unknown)
        return loc == '/splash' ? null : '/splash';
      if (session.status == AuthStatus.signedOut)
        return _public.contains(loc) ? null : '/login';

      final me = session.me!;
      final home = homeFor(me);
      if (loc == '/splash' || _public.contains(loc)) return home;
      if (me.mustChangePassword && loc != '/change-password')
        return '/change-password';
      if (loc == '/workspaces' ||
          loc == '/change-password' ||
          loc == '/notifications' ||
          loc == '/profile') {
        return null;
      }
      if (me.active == null) return home;

      // Role guards: a member can never reach owner/staff areas and vice versa.
      final role = me.active!.role;
      if ((loc.startsWith('/owner') || loc == '/assistant') && role != 'owner')
        return home;
      if (loc.startsWith('/staff') && role != 'staff') return home;
      if (loc.startsWith('/member') && role != 'member') return home;
      if (loc.startsWith('/trainer') && role == 'member') return home;
      if (loc == '/attendance/qr-scan' &&
          (role == 'member' || !me.active!.can('attendance.record'))) {
        return home;
      }
      if (loc == '/attendance/face-kiosk' &&
          (role == 'member' || !me.active!.can('attendance.face_kiosk'))) {
        return home;
      }
      if (loc.startsWith('/manage')) {
        if (role == 'member') return home;
        final entry = _managementPerms.entries
            .where((e) => loc.startsWith(e.key))
            .firstOrNull;
        if (entry != null && !me.active!.can(entry.value)) return home;
      }
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(
          path: '/forgot-password',
          builder: (_, __) => const ForgotPasswordScreen()),
      GoRoute(path: '/workspaces', builder: (_, __) => const WorkspaceScreen()),
      GoRoute(
          path: '/change-password',
          builder: (_, __) => const ChangePasswordScreen()),
      GoRoute(path: '/no-access', builder: (_, __) => const NoAccessScreen()),
      GoRoute(
          path: '/notifications',
          builder: (_, __) => const NotificationsScreen()),
      GoRoute(path: '/profile', builder: (_, __) => const ProfileScreen()),
      GoRoute(path: '/owner', builder: (_, __) => const OwnerShell()),
      GoRoute(path: '/assistant', builder: (_, __) => const AssistantScreen()),
      GoRoute(path: '/staff', builder: (_, __) => const StaffShell()),
      GoRoute(path: '/member', builder: (_, __) => const MemberShell()),
      GoRoute(
          path: '/manage/members/new',
          builder: (_, __) => const MemberFormScreen()),
      GoRoute(
        path: '/manage/members/:id',
        builder: (_, s) =>
            MemberDetailScreen(memberId: s.pathParameters['id']!),
        routes: [
          GoRoute(
              path: 'edit',
              builder: (_, s) =>
                  MemberFormScreen(memberId: s.pathParameters['id'])),
        ],
      ),
      GoRoute(
          path: '/trainer/clients',
          builder: (_, __) => const MyClientsScreen(embedded: false)),
      GoRoute(
          path: '/trainer/clients/:id',
          builder: (_, s) =>
              ClientDetailScreen(memberId: s.pathParameters['id']!)),
      GoRoute(path: '/manage/plans', builder: (_, __) => const PlansScreen()),
      GoRoute(
          path: '/manage/payments', builder: (_, __) => const PaymentsScreen()),
      GoRoute(
          path: '/manage/attendance',
          builder: (_, __) => const AttendanceScreen()),
      GoRoute(
          path: '/attendance/qr-scan',
          builder: (_, __) => const QrScannerScreen()),
      GoRoute(
          path: '/attendance/face-kiosk',
          builder: (_, __) => const FaceKioskScreen()),
      GoRoute(
          path: '/manage/enquiries',
          builder: (_, __) => const EnquiriesScreen()),
      GoRoute(
          path: '/manage/workouts', builder: (_, __) => const WorkoutsScreen()),
      GoRoute(
          path: '/manage/expenses', builder: (_, __) => const ExpensesScreen()),
      GoRoute(
          path: '/manage/reports', builder: (_, __) => const ReportsScreen()),
      GoRoute(
          path: '/manage/staff',
          builder: (_, __) => const StaffManagementScreen()),
    ],
  );
});
