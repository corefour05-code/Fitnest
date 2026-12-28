import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import 'attendance_screen.dart';

/// Auto-refreshing rotating QR membership pass shown inside the Member app.
class MemberQrSheet extends ConsumerStatefulWidget {
  const MemberQrSheet({super.key});

  @override
  ConsumerState<MemberQrSheet> createState() => _MemberQrSheetState();
}

class _MemberQrSheetState extends ConsumerState<MemberQrSheet> {
  Json? _qr;
  String? _error;
  int _secondsLeft = 0;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _tick?.cancel();
    setState(() => _error = null);
    try {
      final data = await ref.read(apiProvider).get<Json>('/me/member/qr');
      if (!mounted) return;
      final exp = (data['expires_in'] as int?) ?? 60;
      setState(() {
        _qr = data;
        _secondsLeft = exp;
      });
      _tick = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        if (_secondsLeft <= 1) {
          _load();
        } else {
          setState(() => _secondsLeft--);
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load QR pass.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          FnSpace.xl, FnSpace.sm, FnSpace.xl, FnSpace.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Your check-in QR', style: t.titleLarge),
          const SizedBox(height: FnSpace.xs),
          Text('Show this code at reception to mark attendance.',
              style: t.bodySmall),
          const SizedBox(height: FnSpace.lg),
          if (_error != null)
            ErrorState(error: _error!, onRetry: _load)
          else if (_qr == null)
            const Padding(
              padding: EdgeInsets.all(FnSpace.xxl),
              child: CircularProgressIndicator(),
            )
          else ...[
            Container(
              padding: const EdgeInsets.all(FnSpace.lg),
              decoration: BoxDecoration(
                color: FnColors.white,
                borderRadius: BorderRadius.circular(FnRadius.lg),
                border: Border.all(color: FnColors.line),
              ),
              child: QrImageView(
                data: _qr!['token'] as String,
                size: 210,
                backgroundColor: FnColors.white,
              ),
            ),
            const SizedBox(height: FnSpace.md),
            Text('${_qr!['member_name']} · ${_qr!['member_code']}',
                style: t.titleMedium),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                StatusBadge('${_qr!['membership_status']}'),
                if (_qr!['membership_end_date'] != null) ...[
                  const SizedBox(width: FnSpace.sm),
                  Text('Ends ${dateLabel(_qr!['membership_end_date'])}',
                      style: t.bodySmall),
                ],
              ],
            ),
            const SizedBox(height: FnSpace.md),
            Text('Auto-refreshes in ${_secondsLeft}s',
                style: t.bodySmall?.copyWith(color: FnColors.muted)),
          ],
          const SizedBox(height: FnSpace.md),
          OutlinedButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Refresh now'),
          ),
        ],
      ),
    );
  }
}

/// Camera QR scanner for owners and permitted staff to check members in quickly.
class QrScannerScreen extends ConsumerStatefulWidget {
  const QrScannerScreen({super.key});

  @override
  ConsumerState<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends ConsumerState<QrScannerScreen> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _busy = false;
  String? _statusMsg;
  bool _statusOk = true;
  Timer? _clearTimer;

  @override
  void dispose() {
    _clearTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code == null || !code.startsWith('FN1.')) return;
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    try {
      final res = await api
          .post<Json>('/attendance/qr-check-in', body: {'token': code});
      ref.invalidate(attendanceDayProvider);
      _showResult(
          true, 'Checked in: ${res['member_name']} (${res['member_code']})');
    } on ApiException catch (e) {
      if (e.code == 'membership_inactive' &&
          (ref.read(workspaceProvider)?.can('attendance.modify') ?? false)) {
        final ok = mounted &&
            await confirmAction(
              context,
              title: 'Membership inactive',
              message: '${e.message}\n\nCheck in anyway? (Logged in audit)',
              confirmLabel: 'Check in',
            );
        if (ok) {
          try {
            final res = await api.post<Json>('/attendance/qr-check-in', body: {
              'token': code,
              'override_inactive_membership': true,
            });
            ref.invalidate(attendanceDayProvider);
            _showResult(true, 'Override check-in: ${res['member_name']}');
          } on ApiException catch (e2) {
            _showResult(false, e2.message);
          }
        } else {
          _showResult(false, e.message);
        }
      } else {
        _showResult(false, e.message);
      }
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showResult(bool ok, String msg) {
    _clearTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _statusOk = ok;
      _statusMsg = msg;
    });
    _clearTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _statusMsg = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan member QR'),
        backgroundColor: FnColors.ink,
        foregroundColor: FnColors.white,
        actions: [
          IconButton(
            tooltip: 'Switch camera',
            icon: const Icon(Icons.cameraswitch_outlined),
            onPressed: _controller.switchCamera,
          ),
          IconButton(
            tooltip: 'Toggle flash',
            icon: const Icon(Icons.flash_on_outlined),
            onPressed: _controller.toggleTorch,
          ),
        ],
      ),
      backgroundColor: FnColors.ink,
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _statusMsg == null
                      ? FnColors.lime
                      : (_statusOk ? FnColors.success : FnColors.danger),
                  width: 3,
                ),
                borderRadius: BorderRadius.circular(FnRadius.lg),
              ),
            ),
          ),
          Positioned(
            left: FnSpace.lg,
            right: FnSpace.lg,
            bottom: FnSpace.xxl,
            child: Container(
              padding: const EdgeInsets.all(FnSpace.lg),
              decoration: BoxDecoration(
                color: _statusMsg == null
                    ? const Color(0xCC101315)
                    : (_statusOk ? FnColors.success : FnColors.danger),
                borderRadius: BorderRadius.circular(FnRadius.md),
              ),
              child: Text(
                _statusMsg ?? 'Point the camera at the member\'s Fitnest QR card.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: FnColors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
