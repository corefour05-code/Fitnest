import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/widgets.dart';
import '../owner/owner_shell.dart';
import 'attendance_screen.dart';

/// Displays [CameraPreview] with natural aspect ratio (cropped to cover) so the image is never stretched or squished.
class _ProperCameraPreview extends StatelessWidget {
  const _ProperCameraPreview(this.controller);

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    final previewSize = controller.value.previewSize;
    if (previewSize == null) {
      return CameraPreview(controller);
    }
    // Android CameraX reports previewSize in landscape (width > height); swap for portrait UI.
    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: previewSize.height,
            height: previewSize.width,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}

/// Builds a normalized 192-float geometric face signature from ML Kit landmarks & head angles.
///
/// NOTE: For production biometric security, swap this extractor with an Apache-2.0 TFLite model
/// (e.g. MobileFaceNet or OpenCV SFace) — do NOT bundle non-commercial InsightFace `buffalo_l` weights.
List<double> extractFaceEmbedding(Face face) {
  final box = face.boundingBox;
  final w = math.max(box.width, 1.0);
  final h = math.max(box.height, 1.0);
  final cx = box.center.dx;
  final cy = box.center.dy;

  final points = <math.Point<int>?>[
    face.landmarks[FaceLandmarkType.leftEye]?.position,
    face.landmarks[FaceLandmarkType.rightEye]?.position,
    face.landmarks[FaceLandmarkType.noseBase]?.position,
    face.landmarks[FaceLandmarkType.leftMouth]?.position,
    face.landmarks[FaceLandmarkType.rightMouth]?.position,
    face.landmarks[FaceLandmarkType.bottomMouth]?.position,
    face.landmarks[FaceLandmarkType.leftCheek]?.position,
    face.landmarks[FaceLandmarkType.rightCheek]?.position,
    face.landmarks[FaceLandmarkType.leftEar]?.position,
    face.landmarks[FaceLandmarkType.rightEar]?.position,
  ];

  final raw = <double>[];
  final normPts = points
      .map((p) => p == null ? null : ((p.x - cx) / w, (p.y - cy) / h))
      .toList();

  for (final p in normPts) {
    raw.add(p?.$1 ?? 0.0);
    raw.add(p?.$2 ?? 0.0);
  }
  for (var i = 0; i < normPts.length; i++) {
    for (var j = i + 1; j < normPts.length; j++) {
      final a = normPts[i];
      final b = normPts[j];
      if (a == null || b == null) {
        raw.add(0.0);
      } else {
        final dx = a.$1 - b.$1;
        final dy = a.$2 - b.$2;
        raw.add(math.sqrt(dx * dx + dy * dy));
      }
    }
  }
  final vec = List<double>.filled(192, 0.0);
  for (var i = 0; i < raw.length && i < 192; i++) {
    vec[i] = raw[i];
  }
  for (var i = raw.length; i < 192; i++) {
    final a = raw[i % raw.length];
    final b = raw[(i * 7 + 3) % raw.length];
    vec[i] = (a - b) * 0.5;
  }
  return _l2Normalize(vec);
}

List<double> averageEmbeddings(List<List<double>> samples) {
  final n = samples.first.length;
  final avg = List<double>.filled(n, 0.0);
  for (final s in samples) {
    for (var i = 0; i < n; i++) {
      avg[i] += s[i];
    }
  }
  for (var i = 0; i < n; i++) {
    avg[i] /= samples.length;
  }
  return _l2Normalize(avg);
}

List<double> _l2Normalize(List<double> v) {
  var sum = 0.0;
  for (final x in v) {
    sum += x * x;
  }
  final norm = math.sqrt(sum);
  if (norm < 1e-8) return v;
  return v.map((x) => x / norm).toList();
}

double cosineSimilarity(List<double> a, List<double> b) {
  if (a.length != b.length || a.isEmpty) return 0.0;
  var dot = 0.0;
  var na = 0.0;
  var nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  final denom = math.sqrt(na) * math.sqrt(nb);
  return denom < 1e-8 ? 0.0 : dot / denom;
}

/// Result returned by [FaceEnrollScreen] when opened in `captureOnly` mode (e.g. during member registration).
class CapturedFace {
  const CapturedFace({
    required this.embedding,
    required this.sampleCount,
    required this.consent,
  });

  final List<double> embedding;
  final int sampleCount;
  final bool consent;
}

/// Enroll or update a member's face template (3 captures + explicit DPDP biometric consent).
class FaceEnrollScreen extends ConsumerStatefulWidget {
  const FaceEnrollScreen({
    super.key,
    this.memberId,
    required this.memberName,
    this.captureOnly = false,
  });

  final String? memberId;
  final String memberName;
  final bool captureOnly;

  @override
  ConsumerState<FaceEnrollScreen> createState() => _FaceEnrollScreenState();
}

class _FaceEnrollScreenState extends ConsumerState<FaceEnrollScreen> {
  CameraController? _cam;
  final _detector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      enableClassification: true,
      performanceMode: FaceDetectorMode.accurate,
    ),
  );
  bool _ready = false;
  bool _capturing = false;
  bool _consent = false;
  String _hint = 'Look straight at the camera and tap Capture (0/3).';
  final _samples = <List<double>>[];

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      final front = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      final ctrl =
          CameraController(front, ResolutionPreset.medium, enableAudio: false);
      await ctrl.initialize();
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      setState(() {
        _cam = ctrl;
        _ready = true;
      });
    } catch (e) {
      if (mounted) setState(() => _hint = 'Camera unavailable: $e');
    }
  }

  @override
  void dispose() {
    _cam?.dispose();
    _detector.close();
    super.dispose();
  }

  Future<void> _capture() async {
    if (!_ready || _capturing || _cam == null) return;
    setState(() {
      _capturing = true;
      _hint = 'Detecting face...';
    });
    try {
      final shot = await _cam!.takePicture();
      final faces =
          await _detector.processImage(InputImage.fromFilePath(shot.path));
      try {
        await File(shot.path).delete();
      } catch (_) {}
      if (faces.isEmpty) {
        setState(
            () => _hint = 'No face found. Move closer with good lighting.');
        return;
      }
      if (faces.length > 1) {
        setState(() =>
            _hint = 'Multiple faces detected. Keep only one person in frame.');
        return;
      }
      final emb = extractFaceEmbedding(faces.first);
      _samples.add(emb);
      if (_samples.length < 3) {
        final next = _samples.length == 1
            ? 'Turn slightly left and tap Capture (1/3).'
            : 'Turn slightly right and tap Capture (2/3).';
        setState(() => _hint = next);
      } else {
        setState(
            () => _hint = 'All 3 angles captured. Confirm consent and tap Save.');
      }
    } catch (e) {
      setState(() => _hint = 'Capture failed: $e');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _save() async {
    if (!_consent || _samples.isEmpty) return;
    final avg = averageEmbeddings(_samples);
    if (widget.captureOnly || widget.memberId == null) {
      Navigator.pop(
        context,
        CapturedFace(
          embedding: avg,
          sampleCount: _samples.length,
          consent: true,
        ),
      );
      return;
    }
    await runAction(
      context,
      () => ref.read(apiProvider).post<Json>('/attendance/face/enroll', body: {
        'member_id': widget.memberId,
        'embedding': avg,
        'model_version': 'mlkit_geom_v1',
        'sample_count': _samples.length,
        'consent': true,
      }),
      success: 'Face registered for ${widget.memberName}',
    );
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Register face · ${widget.memberName}')),
      body: Column(
        children: [
          Expanded(
            child: _ready && _cam != null
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      _ProperCameraPreview(_cam!),
                      Center(
                        child: Container(
                          width: 220,
                          height: 290,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: _samples.length >= 3
                                  ? FnColors.success
                                  : FnColors.lime,
                              width: 3,
                            ),
                            borderRadius: BorderRadius.circular(140),
                          ),
                        ),
                      ),
                    ],
                  )
                : Center(child: Text(_hint)),
          ),
          Container(
            color: FnColors.white,
            padding: const EdgeInsets.all(FnSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_hint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: FnSpace.xs),
                const Text(
                  'Only an encrypted numeric template is stored — never raw photos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: FnColors.muted),
                ),
                const SizedBox(height: FnSpace.sm),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _consent,
                  onChanged: (v) => setState(() => _consent = v ?? false),
                  title: const Text(
                    'Member consents to storing face data for attendance only (can be deleted anytime).',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                const SizedBox(height: FnSpace.sm),
                Row(
                  children: [
                    if (_samples.length < 3)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _capturing || !_ready ? null : _capture,
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: Text('Capture (${_samples.length}/3)'),
                        ),
                      )
                    else
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                              backgroundColor: FnColors.ink,
                              foregroundColor: FnColors.lime),
                          onPressed: _consent ? _save : null,
                          icon: const Icon(Icons.check),
                          label: const Text('Save face'),
                        ),
                      ),
                    if (_samples.isNotEmpty) ...[
                      const SizedBox(width: FnSpace.sm),
                      OutlinedButton(
                        onPressed: () => setState(() {
                          _samples.clear();
                          _hint =
                              'Cleared. Look straight and tap Capture (0/3).';
                        }),
                        child: const Text('Reset'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen hands-free mobile attendance kiosk for Premium gyms.
///
/// Automatically detects & matches faces continuously with no button press required.
/// Sessions stay open across scans and auto-close after 2 hours of inactivity at the last-seen time.
class FaceKioskScreen extends ConsumerStatefulWidget {
  const FaceKioskScreen({super.key});

  @override
  ConsumerState<FaceKioskScreen> createState() => _FaceKioskScreenState();
}

class _FaceKioskScreenState extends ConsumerState<FaceKioskScreen> {
  static const _matchThreshold = 0.965;

  CameraController? _cam;
  final _detector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      enableClassification: true,
      performanceMode: FaceDetectorMode.fast,
    ),
  );
  List<Json> _templates = const [];
  bool _loadingTpls = true;
  bool _ready = false;
  bool _scanning = false;
  bool _paused = false;
  bool _autoEnabled = true;
  String? _error;
  Json? _result;
  Timer? _autoTimer;
  Timer? _resetTimer;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    await Future.wait([_loadTemplates(), _initCamera()]);
    _startAutoLoop();
  }

  void _startAutoLoop() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!mounted ||
          !_autoEnabled ||
          _paused ||
          _scanning ||
          !_ready ||
          _loadingTpls ||
          _templates.isEmpty) {
        return;
      }
      _scanOnce(silentNoFace: true);
    });
  }

  Future<void> _loadTemplates() async {
    try {
      final res =
          await ref.read(apiProvider).get<Json>('/attendance/face/templates');
      if (!mounted) return;
      setState(() {
        _templates = (res['templates'] as List).cast<Json>();
        _loadingTpls = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loadingTpls = false;
        });
      }
    }
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      final front = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      final ctrl =
          CameraController(front, ResolutionPreset.medium, enableAudio: false);
      await ctrl.initialize();
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      setState(() {
        _cam = ctrl;
        _ready = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Camera unavailable: $e');
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _resetTimer?.cancel();
    _cam?.dispose();
    _detector.close();
    super.dispose();
  }

  Future<void> _scanOnce({bool silentNoFace = false}) async {
    if (_scanning || _paused || !_ready || _cam == null) return;
    if (_templates.isEmpty) {
      if (!silentNoFace) {
        _flash({
          'status': 'no_templates',
          'message':
              'No member faces enrolled yet. Open a member profile to register faces.',
        });
      }
      return;
    }
    setState(() => _scanning = true);
    try {
      final shot = await _cam!.takePicture();
      final faces =
          await _detector.processImage(InputImage.fromFilePath(shot.path));
      try {
        await File(shot.path).delete();
      } catch (_) {}
      if (!mounted) return;
      if (faces.isEmpty) {
        if (!silentNoFace) {
          _flash({
            'status': 'not_found',
            'message': 'No face detected. Step closer and face the light.'
          });
        }
        return;
      }
      final vec = extractFaceEmbedding(faces.first);
      Json? best;
      var bestScore = -1.0;
      for (final t in _templates) {
        final stored =
            (t['embedding'] as List).cast<num>().map((x) => x.toDouble()).toList();
        final score = cosineSimilarity(vec, stored);
        if (score > bestScore) {
          bestScore = score;
          best = t;
        }
      }
      if (best == null || bestScore < _matchThreshold) {
        _flash({
          'status': 'unknown',
          'message':
              'Face not recognized (${(bestScore * 100).toStringAsFixed(0)}%). Stand straight in good light.',
        }, seconds: 2);
        return;
      }
      final res = await ref.read(apiProvider).post<Json>(
        '/attendance/face/check-in',
        body: {
          'member_id': best['member_id'],
          'confidence': bestScore.clamp(0.0, 1.0),
        },
      );
      ref.invalidate(attendanceDayProvider);
      ref.invalidate(ownerDashboardProvider);
      _flash(res, seconds: 3);
    } on ApiException catch (e) {
      if (!silentNoFace) _flash({'status': 'error', 'message': e.message});
    } catch (_) {
      // Ignore transient camera frame errors in auto mode.
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _flash(Json res, {int seconds = 3}) {
    _resetTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _result = res;
      _paused = true;
    });
    _resetTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) {
        setState(() {
          _result = null;
          _paused = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _result?['status'] as String?;
    final isOk = status == 'checked_in' ||
        status == 'session_updated' ||
        status == 'already_checked_in';
    final isWarn = status == 'membership_inactive';
    final borderColor = _result == null
        ? (_autoEnabled ? FnColors.lime : FnColors.muted)
        : isOk
            ? FnColors.success
            : (isWarn ? FnColors.warning : FnColors.danger);

    return Scaffold(
      backgroundColor: FnColors.ink,
      appBar: AppBar(
        backgroundColor: FnColors.ink,
        foregroundColor: FnColors.white,
        title: Text('Face Kiosk (${_templates.length})'),
        actions: [
          IconButton(
            tooltip: _autoEnabled ? 'Pause auto-scan' : 'Resume auto-scan',
            icon: Icon(_autoEnabled ? Icons.pause_circle_outline : Icons.play_circle_outline),
            onPressed: () => setState(() => _autoEnabled = !_autoEnabled),
          ),
          IconButton(
            tooltip: 'Refresh enrolled faces',
            icon: const Icon(Icons.sync),
            onPressed: _loadTemplates,
          ),
        ],
      ),
      body: _error != null
          ? ErrorState(error: _error!, onRetry: _boot)
          : Stack(
              fit: StackFit.expand,
              children: [
                if (_ready && _cam != null) _ProperCameraPreview(_cam!),
                Center(
                  child: Container(
                    width: 240,
                    height: 310,
                    decoration: BoxDecoration(
                      border: Border.all(color: borderColor, width: 4),
                      borderRadius: BorderRadius.circular(150),
                    ),
                  ),
                ),
                Positioned(
                  left: FnSpace.lg,
                  right: FnSpace.lg,
                  top: FnSpace.md,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: FnSpace.md, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xBB101315),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(
                          _autoEnabled ? Icons.sensors : Icons.pause,
                          size: 14,
                          color: _autoEnabled ? FnColors.lime : FnColors.muted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _autoEnabled
                              ? (_scanning
                                  ? 'Detecting face…'
                                  : 'Auto-scanning · Stand in frame')
                              : 'Auto-scan paused',
                          style: const TextStyle(
                            color: FnColors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
                Positioned(
                  left: FnSpace.lg,
                  right: FnSpace.lg,
                  bottom: FnSpace.xxl,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_result != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(FnSpace.lg),
                          decoration: BoxDecoration(
                            color: isOk
                                ? FnColors.success
                                : (isWarn ? FnColors.warning : FnColors.danger),
                            borderRadius: BorderRadius.circular(FnRadius.md),
                          ),
                          child: Column(children: [
                            Text(
                              (_result!['member_name'] as String?) ??
                                  (_result!['message'] as String? ?? ''),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: FnColors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (_result!['member_name'] != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                '${_result!['message']}'
                                '${_result!['days_remaining'] != null && (_result!['days_remaining'] as int) > 0 ? ' · ${_result!['days_remaining']} days left' : ''}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: FnColors.white),
                              ),
                            ],
                          ]),
                        ),
                        const SizedBox(height: FnSpace.sm),
                      ],
                      Text(
                        'Sessions auto-close after 2 hours idle. Tap the pause icon above anytime.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: FnColors.white.withValues(alpha: 0.75),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
