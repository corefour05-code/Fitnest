import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../common/member_picker.dart';
import '../members/member_detail_screen.dart';
import '../owner/owner_shell.dart';
import 'qr_attendance_screen.dart';

final attendanceDayProvider = FutureProvider.autoDispose
    .family<List<Json>, String>((ref, day) async => (await ref
            .watch(apiProvider)
            .get<List<dynamic>>('/attendance/day', query: {'day': day}))
        .cast<Json>());

/// Daily check-in desk: check members in/out, manual entries and corrections (with audit reason).
class AttendanceScreen extends ConsumerStatefulWidget {
  const AttendanceScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends ConsumerState<AttendanceScreen> {
  DateTime _day = DateTime.now();
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    // Keep live check-ins (from Face Kiosk or member QR on another phone) fresh automatically.
    _poll = Timer.periodic(const Duration(seconds: 25), (_) {
      if (!mounted) return;
      if (isoDate(DateTime.now()) == _key) {
        ref.invalidate(attendanceDayProvider(_key));
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  String get _key => isoDate(_day);

  void _reload() {
    ref.invalidate(attendanceDayProvider(_key));
    ref.invalidate(ownerDashboardProvider);
  }

  Future<void> _checkIn() async {
    final m = await pickMember(context, title: 'Check in member');
    if (m == null || !mounted) return;
    final api = ref.read(apiProvider);
    try {
      await api
          .post<Json>('/attendance/check-in', body: {'member_id': m['id']});
      if (mounted) showSuccess(context, '${m['full_name']} checked in');
    } on ApiException catch (e) {
      if (!mounted) return;
      final ws = ref.read(workspaceProvider)!;
      if (e.code == 'membership_inactive' && ws.can('attendance.modify')) {
        final ok = await confirmAction(context,
            title: 'Membership not active',
            message:
                '${e.message}\n\nCheck in anyway? This override is recorded in the audit log.',
            confirmLabel: 'Check in anyway');
        if (ok && mounted) {
          await runAction(
              context,
              () => api.post<Json>('/attendance/check-in', body: {
                    'member_id': m['id'],
                    'override_inactive_membership': true
                  }),
              success: '${m['full_name']} checked in');
        }
      } else {
        showError(context, e);
      }
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    final list = ref.watch(attendanceDayProvider(_key));
    final t = Theme.of(context).textTheme;
    final isToday = isoDate(DateTime.now()) == _key;

    final body = Column(children: [
      Padding(
        padding:
            const EdgeInsets.fromLTRB(FnSpace.sm, FnSpace.sm, FnSpace.sm, 0),
        child: Row(children: [
          IconButton(
            tooltip: 'Previous day',
            onPressed: () =>
                setState(() => _day = _day.subtract(const Duration(days: 1))),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: TextButton(
              onPressed: () async {
                final d = await showDatePicker(
                    context: context,
                    initialDate: _day,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now());
                if (d != null) setState(() => _day = d);
              },
              child: Text(
                  isToday ? 'Today · ${dateLabel(_key)}' : dateLabel(_key)),
            ),
          ),
          IconButton(
            tooltip: 'Next day',
            onPressed: isToday
                ? null
                : () =>
                    setState(() => _day = _day.add(const Duration(days: 1))),
            icon: const Icon(Icons.chevron_right),
          ),
        ]),
      ),
      if (ws.writeAllowed &&
          (ws.can('attendance.view') ||
              ws.can('attendance.record') ||
              ws.can('attendance.face_kiosk')))
        Padding(
          padding: const EdgeInsets.fromLTRB(
              FnSpace.lg, 0, FnSpace.lg, FnSpace.xs),
          child: Wrap(spacing: FnSpace.sm, runSpacing: FnSpace.xs, children: [
            if (ws.can('attendance.view'))
              OutlinedButton.icon(
                icon: Icon(
                  ws.hasFeature('qr_attendance')
                      ? Icons.qr_code_2
                      : Icons.lock_outline,
                  size: 18,
                ),
                label: const Text('Gym QR'),
                onPressed: () {
                  if (!ws.hasFeature('qr_attendance')) {
                    showModalBottomSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        height: 360,
                        child: LockedFeature(
                            title: 'Permanent Gym QR', planNeeded: 'Standard'),
                      ),
                    );
                    return;
                  }
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => const GymQrPosterSheet(),
                  );
                },
              ),
            if (ws.can('attendance.record'))
              OutlinedButton.icon(
                icon: Icon(
                  ws.hasFeature('qr_attendance')
                      ? Icons.qr_code_scanner
                      : Icons.lock_outline,
                  size: 18,
                ),
                label: const Text('Scan QR'),
                onPressed: () {
                  if (!ws.hasFeature('qr_attendance')) {
                    showModalBottomSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        height: 360,
                        child: LockedFeature(
                            title: 'QR code check-in', planNeeded: 'Standard'),
                      ),
                    );
                    return;
                  }
                  context.push('/attendance/qr-scan');
                },
              ),
            if (ws.can('attendance.face_kiosk'))
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: ws.hasFeature('face_attendance')
                      ? FnColors.ink
                      : FnColors.line,
                  foregroundColor: ws.hasFeature('face_attendance')
                      ? FnColors.lime
                      : FnColors.muted,
                ),
                icon: Icon(
                  ws.hasFeature('face_attendance')
                      ? Icons.face_retouching_natural
                      : Icons.lock_outline,
                  size: 18,
                ),
                label: const Text('Face Kiosk'),
                onPressed: () {
                  if (!ws.hasFeature('face_attendance')) {
                    showModalBottomSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        height: 360,
                        child: LockedFeature(
                            title: 'Face recognition kiosk',
                            planNeeded: 'Premium'),
                      ),
                    );
                    return;
                  }
                  context.push('/attendance/face-kiosk');
                },
              ),
          ]),
        ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(attendanceDayProvider(_key).future),
          child: AsyncView<List<Json>>(
            value: list,
            onRetry: _reload,
            isEmpty: (l) => l.isEmpty,
            empty: EmptyState(
              icon: Icons.event_available_outlined,
              title: 'No check-ins ${isToday ? 'yet today' : 'on this day'}',
            ),
            builder: (rows) {
              final valid = rows.where((r) => r['is_voided'] != true).toList();
              final inside =
                  valid.where((r) => r['check_out_at'] == null).length;
              return ListView(
                  padding: const EdgeInsets.fromLTRB(
                      FnSpace.lg, FnSpace.sm, FnSpace.lg, 96),
                  children: [
                    StatGrid(children: [
                      StatCard(
                          label: 'Check-ins',
                          value: '${valid.length}',
                          icon: Icons.login),
                      StatCard(
                          label: 'In the gym now',
                          value: isToday ? '$inside' : '—',
                          icon: Icons.groups_outlined),
                    ]),
                    const SizedBox(height: FnSpace.md),
                    ListCard(children: [
                      for (final r in rows)
                        ListTile(
                          title: Text(r['member_name'] as String,
                              style: TextStyle(
                                  decoration: r['is_voided'] == true
                                      ? TextDecoration.lineThrough
                                      : null)),
                          subtitle: Text(
                            _formatVisitSubtitle(r),
                            style: t.bodySmall,
                          ),
                          trailing: r['is_voided'] == true
                              ? const StatusBadge('reversed', label: 'Voided')
                              : _actions(r, ws),
                        ),
                    ]),
                  ]);
            },
          ),
        ),
      ),
    ]);

    final fab = ws.can('attendance.record') && ws.writeAllowed
        ? FloatingActionButton.extended(
            heroTag: 'checkin',
            backgroundColor: FnColors.lime,
            foregroundColor: FnColors.ink,
            onPressed: _checkIn,
            icon: const Icon(Icons.login),
            label: const Text('Check in'),
          )
        : null;

    if (widget.embedded) return Scaffold(floatingActionButton: fab, body: body);
    return Scaffold(
      appBar: AppBar(title: const Text('Attendance'), actions: [
        if (ws.can('attendance.modify') && ws.writeAllowed)
          IconButton(
              tooltip: 'Manual entry',
              icon: const Icon(Icons.edit_calendar_outlined),
              onPressed: _manual),
      ]),
      floatingActionButton: fab,
      body: body,
    );
  }

  String _formatVisitSubtitle(Json r) {
    final code = r['member_code'] ?? '';
    final inTime = timeLabel(r['check_in_at']);
    final mins = (r['duration_minutes'] as int?) ?? 0;
    String dur = '';
    if (mins > 0) {
      final h = mins ~/ 60;
      final m = mins % 60;
      dur = h == 0 ? '$m min' : (m == 0 ? '$h hr' : '$h hr $m min');
    }
    final src = r['source'] == 'manual'
        ? ' · manual'
        : r['source'] == 'face'
            ? ' · face'
            : r['source'] == 'qr'
                ? ' · QR'
                : '';
    if (r['check_out_at'] != null) {
      return '$code · $inTime – ${timeLabel(r['check_out_at'])}'
          '${dur.isNotEmpty ? ' ($dur)' : ''}$src';
    }
    final upd = r['updated_at'];
    final hasLatest = upd != null && mins > 0;
    return '$code · In $inTime'
        '${hasLatest ? ' · Latest ${timeLabel(upd)} ($dur in)' : ' · in gym'}$src';
  }

  Widget? _actions(Json r, ActiveWorkspace ws) {
    if (!ws.writeAllowed) return null;
    final api = ref.read(apiProvider);
    final canOut = r['check_out_at'] == null && ws.can('attendance.record');
    final canFix = ws.can('attendance.modify');
    if (!canOut && !canFix) return null;
    return PopupMenuButton<String>(
      onSelected: (v) async {
        if (v == 'out') {
          await runAction(
              context, () => api.post<Json>('/attendance/${r['id']}/check-out'),
              success: 'Checked out');
        } else {
          final reason = await promptText(context,
              title: 'Void this check-in', label: 'Reason', destructive: true);
          if (reason == null || !mounted) return;
          await runAction(
              context,
              () => api.post<Json>('/attendance/${r['id']}/correct',
                  body: {'void': true, 'reason': reason}),
              success: 'Check-in voided');
        }
        _reload();
      },
      itemBuilder: (_) => [
        if (canOut) const PopupMenuItem(value: 'out', child: Text('Check out')),
        if (canFix)
          const PopupMenuItem(
              value: 'void', child: Text('Void (entered in error)')),
      ],
    );
  }

  Future<void> _manual() async {
    final m = await pickMember(context, title: 'Manual attendance for');
    if (m == null || !mounted) return;
    final date = await showDatePicker(
        context: context,
        initialDate: _day,
        firstDate: DateTime(2020),
        lastDate: DateTime.now());
    if (date == null || !mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: const TimeOfDay(hour: 7, minute: 0));
    if (time == null || !mounted) return;
    final reason = await promptText(context,
        title: 'Reason for manual entry', label: 'Reason');
    if (reason == null || !mounted) return;
    final at =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    await runAction(
      context,
      () => ref.read(apiProvider).post<Json>('/attendance/manual', body: {
        'member_id': m['id'],
        'check_in_at': at.toUtc().toIso8601String(),
        'reason': reason
      }),
      success: 'Attendance added',
    );
    setState(() => _day = date);
    _reload();
  }
}
