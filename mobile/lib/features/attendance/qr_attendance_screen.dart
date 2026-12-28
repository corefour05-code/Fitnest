import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';
import '../member/member_shell.dart';
import '../owner/owner_shell.dart';
import 'attendance_screen.dart';

/// Permanent gym reception QR poster (owner generates once; view, download, or share as PNG).
class GymQrPosterSheet extends ConsumerStatefulWidget {
  const GymQrPosterSheet({super.key});

  @override
  ConsumerState<GymQrPosterSheet> createState() => _GymQrPosterSheetState();
}

class _GymQrPosterSheetState extends ConsumerState<GymQrPosterSheet> {
  final _posterKey = GlobalKey();
  Json? _qr;
  String? _error;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = await ref.read(apiProvider).get<Json>('/gym/attendance-qr');
      if (mounted) setState(() => _qr = data);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load gym QR code.');
    }
  }

  Future<void> _shareOrSave() async {
    if (_sharing || _qr == null) return;
    setState(() => _sharing = true);
    try {
      final boundary = _posterKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final dir = await getTemporaryDirectory();
      final slug = '${_qr!['gym_slug'] ?? 'gym'}';
      final file = File('${dir.path}/fitnest-qr-$slug.png');
      await file.writeAsBytes(bytes.buffer.asUint8List());
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'image/png')],
        text:
            '${_qr!['gym_name']} — Permanent Attendance QR Code. Print and place at reception!',
      );
    } catch (e) {
      if (mounted) showError(context, 'Could not export QR image: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            FnSpace.xl, FnSpace.sm, FnSpace.xl, FnSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Permanent Gym QR', style: t.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Generated once and never expires. Print or share it for your reception desk.',
              style: t.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: FnSpace.lg),
            if (_error != null)
              ErrorState(error: _error!, onRetry: _load)
            else if (_qr == null)
              const Padding(
                padding: EdgeInsets.all(FnSpace.xxl),
                child: CircularProgressIndicator(),
              )
            else ...[
              RepaintBoundary(
                key: _posterKey,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(FnSpace.xl),
                  decoration: BoxDecoration(
                    color: FnColors.white,
                    borderRadius: BorderRadius.circular(FnRadius.lg),
                    border: Border.all(color: FnColors.ink, width: 2),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const FnWordmark(name: 'Fitnest', size: 18),
                      const SizedBox(height: FnSpace.md),
                      Text(
                        '${_qr!['gym_name']}',
                        textAlign: TextAlign.center,
                        style: t.headlineSmall?.copyWith(color: FnColors.ink),
                      ),
                      if (_qr!['city'] != null) ...[
                        const SizedBox(height: 2),
                        Text('${_qr!['city']}', style: t.bodySmall),
                      ],
                      const SizedBox(height: FnSpace.lg),
                      QrImageView(
                        data: _qr!['token'] as String,
                        size: 220,
                        backgroundColor: FnColors.white,
                      ),
                      const SizedBox(height: FnSpace.md),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: FnColors.ink,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'SCAN TO CHECK IN',
                          style: TextStyle(
                            color: FnColors.lime,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: FnSpace.xs),
                      const Text(
                        'Open Fitnest app → Scan Gym QR',
                        style: TextStyle(fontSize: 11.5, color: FnColors.muted),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: FnSpace.lg),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: FnColors.ink,
                    foregroundColor: FnColors.lime,
                  ),
                  onPressed: _sharing ? null : _shareOrSave,
                  icon: const Icon(Icons.share_outlined),
                  label: Text(_sharing
                      ? 'Preparing image…'
                      : 'Download / Share QR poster'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Member camera scanner to scan the gym's permanent wall QR poster.
class MemberScanGymQrScreen extends ConsumerStatefulWidget {
  const MemberScanGymQrScreen({super.key});

  @override
  ConsumerState<MemberScanGymQrScreen> createState() =>
      _MemberScanGymQrScreenState();
}

class _MemberScanGymQrScreenState extends ConsumerState<MemberScanGymQrScreen> {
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
    if (code == null || !code.startsWith('FNG1.')) return;
    setState(() => _busy = true);
    try {
      final res = await ref
          .read(apiProvider)
          .post<Json>('/me/member/qr-check-in', body: {'token': code});
      ref.invalidate(memberHomeProvider);
      ref.invalidate(memberAttendanceProvider);
      final st = res['status'] as String?;
      _showResult(
        st != 'membership_inactive',
        '${res['message']}'
            '${res['days_remaining'] != null && (res['days_remaining'] as int) > 0 ? ' · ${res['days_remaining']} days left' : ''}',
      );
    } on ApiException catch (e) {
      _showResult(false, e.message);
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 1800));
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
        title: const Text('Scan Gym QR'),
        backgroundColor: FnColors.ink,
        foregroundColor: FnColors.white,
        actions: [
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
          MobileScanner(controller: _controller, onDetect: _onDetect),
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
                _statusMsg ?? 'Point the camera at the gym reception QR poster.',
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
      ref.invalidate(ownerDashboardProvider);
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
            ref.invalidate(ownerDashboardProvider);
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
