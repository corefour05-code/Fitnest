import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';

class Workspace {
  Workspace(
      {required this.id,
      required this.gymId,
      required this.gymName,
      required this.role,
      this.logoUrl});

  factory Workspace.fromJson(Json j) => Workspace(
        id: j['id'] as String,
        gymId: j['gym_id'] as String,
        gymName: j['gym_name'] as String,
        role: j['role'] as String,
        logoUrl: j['gym_logo_url'] as String?,
      );

  final String id;
  final String gymId;
  final String gymName;
  final String role;
  final String? logoUrl;
}

class ActiveWorkspace extends Workspace {
  ActiveWorkspace.fromJson(Json j)
      : permissions = Set<String>.from(j['permissions'] as List),
        subscriptionStatus = j['subscription_status'] as String?,
        writeAllowed = j['write_allowed'] as bool? ?? true,
        onboardingCompleted = j['onboarding_completed'] as bool? ?? true,
        currency = j['currency'] as String? ?? 'INR',
        memberId = j['member_id'] as String?,
        planCode = j['plan_code'] as String?,
        planName = j['plan_name'] as String?,
        features = Set<String>.from((j['features'] as List?) ?? const []),
        isTrainer = j['is_trainer'] as bool? ?? false,
        super(
          id: j['id'] as String,
          gymId: j['gym_id'] as String,
          gymName: j['gym_name'] as String,
          role: j['role'] as String,
          logoUrl: j['gym_logo_url'] as String?,
        );

  final Set<String> permissions;
  final String? subscriptionStatus;
  final bool writeAllowed;
  final bool onboardingCompleted;
  final String currency;
  final String? memberId;
  final String? planCode;
  final String? planName;

  /// Plan features this gym has (workouts, expenses, ai_assistant ...). Members/staff are never limited.
  final Set<String> features;

  /// Staff or owner with at least one assigned client.
  final bool isTrainer;

  bool get isOwner => role == 'owner';

  /// UI convenience only: the API enforces plan features too.
  bool hasFeature(String feature) => features.contains(feature);

  /// UI convenience only — every action is re-authorised by the backend.
  bool can(String permission) => isOwner || permissions.contains(permission);
}

class Me {
  Me({
    required this.userId,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.mustChangePassword,
    required this.workspaces,
    required this.active,
    required this.home,
  });

  factory Me.fromJson(Json j) {
    final u = j['user'] as Json;
    return Me(
      userId: u['id'] as String,
      fullName: u['full_name'] as String,
      email: u['email'] as String?,
      phone: u['phone'] as String?,
      mustChangePassword: u['must_change_password'] as bool? ?? false,
      workspaces: (j['workspaces'] as List)
          .map((w) => Workspace.fromJson(w as Json))
          .toList(),
      active: j['active_workspace'] == null
          ? null
          : ActiveWorkspace.fromJson(j['active_workspace'] as Json),
      home: j['home'] as String,
    );
  }

  final String userId;
  final String fullName;
  final String? email;
  final String? phone;
  final bool mustChangePassword;
  final List<Workspace> workspaces;
  final ActiveWorkspace? active;

  /// Decided by the server: owner | staff | member | admin | select_workspace | no_access
  final String home;
}

enum AuthStatus { unknown, signedOut, signedIn }

class SessionState {
  const SessionState(this.status, [this.me]);

  final AuthStatus status;
  final Me? me;
}

class SessionController extends Notifier<SessionState> {
  ApiClient get _api => ref.read(apiProvider);

  @override
  SessionState build() {
    final api = ref.read(apiProvider);
    api.onSessionExpired = () => _signedOut();
    api.onTokens = (data) => state =
        SessionState(AuthStatus.signedIn, Me.fromJson(data['me'] as Json));
    return const SessionState(AuthStatus.unknown);
  }

  /// Splash: restore an existing session and let the backend identify the role.
  Future<void> bootstrap() async {
    if (await ref.read(tokenStorageProvider).refreshToken == null) {
      state = const SessionState(AuthStatus.signedOut);
      return;
    }
    try {
      final me = await _api.getCached<Json>('/auth/me', scope: 'session');
      state = SessionState(AuthStatus.signedIn, Me.fromJson(me));
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403) {
        await _signedOut();
      } else {
        state = const SessionState(AuthStatus.signedOut);
      }
    }
  }

  Future<void> _applyTokens(Json data) async {
    await ref.read(tokenStorageProvider).save(
          access: data['access_token'] as String,
          refresh: data['refresh_token'] as String,
        );
    state = SessionState(AuthStatus.signedIn, Me.fromJson(data['me'] as Json));
  }

  Future<void> login(String identifier, String password) async {
    await ref.read(readCacheProvider).clear();
    final data = await _api.post<Json>('/auth/login',
        body: {'identifier': identifier.trim(), 'password': password},
        auth: false);
    await _applyTokens(data);
  }

  Future<void> selectWorkspace(String workspaceId) async {
    final data = await _api
        .post<Json>('/auth/workspace', body: {'workspace_id': workspaceId});
    await ref.read(readCacheProvider).clear();
    await _applyTokens(data);
  }

  Future<void> refreshMe() async {
    final me = await _api.get<Json>('/auth/me');
    state = SessionState(AuthStatus.signedIn, Me.fromJson(me));
  }

  Future<void> logout({bool everywhere = false}) async {
    await ref.read(pushServiceProvider).unregisterDevice();
    try {
      await _api.post<Json>(everywhere ? '/auth/logout-all' : '/auth/logout');
    } catch (_) {
      // Sign out locally even if the server is unreachable.
    }
    await _signedOut();
  }

  Future<void> _signedOut() async {
    await ref.read(tokenStorageProvider).clear();
    await ref.read(readCacheProvider).clear();
    state = const SessionState(AuthStatus.signedOut);
  }
}

final sessionProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);

/// The current workspace; screens below the role shells can rely on it being present.
final workspaceProvider =
    Provider<ActiveWorkspace?>((ref) => ref.watch(sessionProvider).me?.active);

/// Cache scope so offline data is never shown across workspaces.
final cacheScopeProvider =
    Provider<String>((ref) => ref.watch(workspaceProvider)?.id ?? 'none');
