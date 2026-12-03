import 'dart:async';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme.dart';
import '../ar/ar_garment_overlay_painter.dart';
import '../ar/ar_pose_models.dart';
import '../ar/ar_pose_tracker.dart';
import '../models/javanese_clothing_models.dart';

/// Panggung Kamera AR Langsung On-Device (100% Gratis, Offline, Bebas Crash).
///
/// Menampilkan pratinjau kamera langsung dengan overlay multi-lapis busana adat
/// Jawa Tengah (Kepala + Atasan + Jarik Batik + Bros) yang dilacak secara real-time
/// menggunakan Google ML Kit Pose Detection.
class LiveArCameraStage extends StatefulWidget {
  const LiveArCameraStage({
    super.key,
    required this.activeLayers,
    required this.onRemoveSlot,
    required this.onCaptureCleanPhoto,
    this.enableHardwareCamera = true,
    this.isCapturingForStudio = false,
  });

  final Map<ArGarmentSlot, ClothingItem> activeLayers;
  final ValueChanged<ArGarmentSlot> onRemoveSlot;
  final ValueChanged<Uint8List> onCaptureCleanPhoto;
  final bool enableHardwareCamera;
  final bool isCapturingForStudio;

  @override
  State<LiveArCameraStage> createState() => _LiveArCameraStageState();
}

class _LiveArCameraStageState extends State<LiveArCameraStage>
    with WidgetsBindingObserver {
  static const Color _bgMuted = Color(0xFF1A1613);
  static const Color _borderHairline = Color(0xFFE4DDD1);
  static const Color _inkLight = Color(0xFFFAF8F5);

  final Map<String, ui.Image> _imageCache = {};
  final Set<String> _loadingAssets = {};

  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  CameraController? _controller;
  ArPoseTracker? _poseTracker;

  bool _isInitializing = false;
  bool _isStreaming = false;
  bool _isTakingPhoto = false;
  String? _cameraNotice;

  ArBodyPose? _detectedPose;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _preloadActiveLayers();
    if (widget.enableHardwareCamera) {
      _poseTracker = ArPoseTracker();
      _initCamera();
    }
  }

  @override
  void didUpdateWidget(covariant LiveArCameraStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _preloadActiveLayers();
    if (!oldWidget.enableHardwareCamera && widget.enableHardwareCamera) {
      _poseTracker ??= ArPoseTracker();
      _initCamera();
    } else if (oldWidget.enableHardwareCamera && !widget.enableHardwareCamera) {
      _stopAndDisposeCamera();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _stopAndDisposeCamera();
    } else if (state == AppLifecycleState.resumed &&
        widget.enableHardwareCamera &&
        !_isInitializing) {
      _initCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopAndDisposeCamera();
    _poseTracker?.dispose();
    for (final img in _imageCache.values) {
      img.dispose();
    }
    _imageCache.clear();
    super.dispose();
  }

  Future<void> _preloadActiveLayers() async {
    for (final item in widget.activeLayers.values) {
      final rig = ArGarmentRigConfig.forItem(item);
      if (rig == null) continue;
      if (_imageCache.containsKey(rig.assetPath) ||
          _loadingAssets.contains(rig.assetPath)) {
        continue;
      }
      _loadingAssets.add(rig.assetPath);
      try {
        final data = await rootBundle.load(rig.assetPath);
        final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(),
          targetWidth: 512,
        );
        final frame = await codec.getNextFrame();
        codec.dispose();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        setState(() {
          _imageCache[rig.assetPath] = frame.image;
        });
      } catch (e) {
        debugPrint('LiveArCameraStage asset load skipped (${rig.assetPath}): $e');
      } finally {
        _loadingAssets.remove(rig.assetPath);
      }
    }
  }

  Future<void> _initCamera({int? preferredIndex}) async {
    if (_isInitializing || !mounted) return;
    setState(() {
      _isInitializing = true;
      _cameraNotice = null;
    });

    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
      }
      if (!mounted) return;

      if (_cameras.isEmpty) {
        setState(() {
          _isInitializing = false;
          _cameraNotice =
              'Kamera tidak terdeteksi di perangkat ini. Menampilkan pratinjau studio.';
        });
        return;
      }

      if (preferredIndex != null &&
          preferredIndex >= 0 &&
          preferredIndex < _cameras.length) {
        _cameraIndex = preferredIndex;
      } else {
        final frontIdx = _cameras.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
        );
        _cameraIndex = frontIdx >= 0 ? frontIdx : 0;
      }

      await _stopAndDisposeCamera();
      if (!mounted) return;

      final selectedCamera = _cameras[_cameraIndex];
      final formatGroup = defaultTargetPlatform == TargetPlatform.iOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420;

      final controller = CameraController(
        selectedCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: formatGroup,
      );

      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      _controller = controller;
      _poseTracker?.resetSmoothing();

      setState(() {
        _isInitializing = false;
        _cameraNotice = null;
      });

      await _startPoseStream(controller, selectedCamera);
    } on CameraException catch (e) {
      if (!mounted) return;
      final isDenied = e.code.toLowerCase().contains('access') ||
          e.code.toLowerCase().contains('denied') ||
          e.code.toLowerCase().contains('permission');
      setState(() {
        _isInitializing = false;
        _cameraNotice = isDenied
            ? 'Izin kamera belum diberikan. Aktifkan izin kamera untuk mencoba langsung.'
            : 'Kamera tidak dapat dibuka saat ini. Menampilkan pratinjau studio.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _cameraNotice =
            'Kamera tidak tersedia di lingkungan ini. Menampilkan pratinjau studio.';
      });
    }
  }

  Future<void> _startPoseStream(
    CameraController controller,
    CameraDescription camera,
  ) async {
    if (kIsWeb || _isStreaming || !controller.value.isInitialized) return;
    try {
      _isStreaming = true;
      final isFront = camera.lensDirection == CameraLensDirection.front;
      await controller.startImageStream((CameraImage frame) {
        _poseTracker
            ?.processCameraImage(
              frame,
              sensorOrientation: camera.sensorOrientation,
              isFrontCamera: isFront,
            )
            .then((pose) {
          if (!mounted || pose == null) return;
          setState(() => _detectedPose = pose);
        });
      });
    } catch (e) {
      _isStreaming = false;
      debugPrint('LiveArCameraStage stream start skipped: $e');
    }
  }

  Future<void> _stopImageStreamIfActive() async {
    final controller = _controller;
    if (controller == null || !_isStreaming) return;
    _isStreaming = false;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
  }

  Future<void> _stopAndDisposeCamera() async {
    await _stopImageStreamIfActive();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }

  Future<void> _flipCamera() async {
    if (_cameras.length < 2 || _isInitializing || _isTakingPhoto) return;
    HapticFeedback.selectionClick();
    final nextIndex = (_cameraIndex + 1) % _cameras.length;
    setState(() => _detectedPose = null);
    await _initCamera(preferredIndex: nextIndex);
  }

  Future<void> _captureForStudio() async {
    final controller = _controller;
    if (_isTakingPhoto ||
        widget.isCapturingForStudio ||
        controller == null ||
        !controller.value.isInitialized) {
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _isTakingPhoto = true);

    try {
      // Hentikan image stream dulu agar CameraX tidak crash saat takePicture()
      await _stopImageStreamIfActive();
      final XFile photo = await controller.takePicture();
      final bytes = await photo.readAsBytes();
      if (!mounted) return;

      if (bytes.isNotEmpty) {
        widget.onCaptureCleanPhoto(bytes);
      }
    } catch (e) {
      debugPrint('LiveArCameraStage capture error: $e');
      if (mounted) {
        setState(() {
          _cameraNotice = 'Gagal mengambil potret dari kamera. Silakan coba lagi.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isTakingPhoto = false);
        final ctrl = _controller;
        if (ctrl != null &&
            ctrl.value.isInitialized &&
            _cameras.isNotEmpty &&
            _cameraIndex < _cameras.length) {
          _startPoseStream(ctrl, _cameras[_cameraIndex]);
        }
      }
    }
  }

  LoadedArLayer? _layerFor(ArGarmentSlot slot) {
    final item = widget.activeLayers[slot];
    if (item == null) return null;
    final rig = ArGarmentRigConfig.forItem(item);
    if (rig == null) return null;
    final img = _imageCache[rig.assetPath];
    if (img == null) return null;
    return LoadedArLayer(config: rig, image: img);
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxStageHeight = (screenHeight * 0.52).clamp(300.0, 480.0);
    final controller = _controller;
    final hasLiveCamera = controller != null && controller.value.isInitialized;
    final useFallbackPose = kIsWeb || !hasLiveCamera;
    final effectivePose =
        useFallbackPose ? ArBodyPose.defaultStudioPose : _detectedPose;

    final statusLabel = !widget.enableHardwareCamera
        ? 'Pratinjau Studio'
        : !hasLiveCamera
            ? (_isInitializing ? 'Menyiapkan kamera...' : 'Pratinjau Studio')
            : kIsWeb
                ? 'Kamera Web · Pratinjau AR'
                : (_detectedPose != null
                    ? 'Pelacakan aktif'
                    : 'Posisikan tubuh di tengah');

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxStageHeight),
      child: AspectRatio(
        aspectRatio: 3 / 4,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: _bgMuted,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderHairline, width: 1.0),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Pratinjau Kamera Asli atau Latar Studio Gelap Minimalis
              if (hasLiveCamera)
                FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: controller.value.previewSize?.height ?? 720,
                    height: controller.value.previewSize?.width ?? 1280,
                    child: CameraPreview(controller),
                  ),
                )
              else
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF28221D), Color(0xFF171310)],
                    ),
                  ),
                ),

              // 2. Lapisan Overlay AR Busana Adat Multi-Slot
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('ar_garment_overlay_canvas'),
                      painter: ArGarmentOverlayPainter(
                        pose: effectivePose,
                        headwearLayer: _layerFor(ArGarmentSlot.headwear),
                        upperBodyLayer: _layerFor(ArGarmentSlot.upperBody),
                        lowerBodyLayer: _layerFor(ArGarmentSlot.lowerBody),
                        chestAccessoryLayer:
                            _layerFor(ArGarmentSlot.chestAccessory),
                        showFramingGuideWhenIdle: !useFallbackPose,
                      ),
                    ),
                  ),
                ),
              ),

              // 3. Indikator Status Minimalis & Tombol Ganti Kamera (Top HUD)
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xB8181512),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: const Color(0x33FAF8F5),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _detectedPose != null
                                    ? const Color(0xFF8FD19E)
                                    : const Color(0xFFE4C590),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                statusLabel,
                                style: JText.sans(
                                  11,
                                  weight: FontWeight.w500,
                                  color: _inkLight,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_cameras.length >= 2) ...[
                      const SizedBox(width: 8),
                      Material(
                        color: const Color(0xB8181512),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _flipCamera,
                          child: const SizedBox(
                            width: 36,
                            height: 36,
                            child: Icon(
                              Icons.cameraswitch_outlined,
                              size: 18,
                              color: _inkLight,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // 4. Pesan halus jika kamera tidak tersedia
              if (_cameraNotice != null && !hasLiveCamera)
                Positioned(
                  left: 14,
                  right: 14,
                  top: 56,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC181512),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0x33E4C590),
                        width: 0.7,
                      ),
                    ),
                    child: Text(
                      _cameraNotice!,
                      style: JText.sans(
                        11,
                        color: const Color(0xFFEAE3D8),
                        height: 1.35,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),

              // 5. Bottom HUD: Chip Lapisan Aktif + Tombol Potret Studio
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.activeLayers.isNotEmpty)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (final entry in widget.activeLayers.entries)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: GestureDetector(
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    widget.onRemoveSlot(entry.key);
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xCC181512),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: const Color(0x4DFED897),
                                        width: 0.75,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          entry.key.label,
                                          style: JText.sans(
                                            10.5,
                                            weight: FontWeight.w600,
                                            color: _inkLight,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(
                                          Icons.close_rounded,
                                          size: 12,
                                          color: Color(0xFFD6CEC2),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (hasLiveCamera) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 42,
                        child: ElevatedButton.icon(
                          onPressed: (_isTakingPhoto ||
                                  widget.isCapturingForStudio)
                              ? null
                              : _captureForStudio,
                          icon: _isTakingPhoto
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: Color(0xFF181512),
                                  ),
                                )
                              : const Icon(
                                  Icons.camera_alt_outlined,
                                  size: 16,
                                ),
                          label: Text(
                            _isTakingPhoto
                                ? 'Mengambil potret...'
                                : 'Potret Realistis',
                            style: JText.sans(
                              12,
                              weight: FontWeight.w600,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xF2FAF8F5),
                            foregroundColor: const Color(0xFF181512),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(21),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
