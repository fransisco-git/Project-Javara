import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

import 'ar_pose_models.dart';

/// Pelacak pose tubuh & kepala real-time berbasis Google ML Kit (on-device, $0).
///
/// Dirancang tahan crash di seluruh perangkat:
/// - Hanya aktif di Android/iOS (`kIsWeb` diabaikan aman).
/// - Frame-drop throttle (`minInterval = 45ms`, ~20 FPS) agar antrean frame
///   tidak menumpuk atau membuat UI patah-patah.
/// - Otomatis mengonversi CameraX 3-plane `YUV_420_888` ke NV21 sebelum
///   diberikan ke ML Kit.
class ArPoseTracker {
  ArPoseTracker({
    this.minInterval = const Duration(milliseconds: 45),
    this.minConfidence = 0.52,
  }) : _detector = kIsWeb
            ? null
            : PoseDetector(
                options: PoseDetectorOptions(
                  mode: PoseDetectionMode.stream,
                  model: PoseDetectionModel.base,
                ),
              );

  final Duration minInterval;
  final double minConfidence;
  final PoseDetector? _detector;
  final ArPoseSmoother _smoother = ArPoseSmoother();
  final Stopwatch _frameClock = Stopwatch()..start();

  bool _isBusy = false;
  bool _disposed = false;

  void resetSmoothing() => _smoother.reset();

  /// Memproses satu frame `CameraImage` secara non-blocking.
  /// Mengembalikan `null` jika frame di-skip (throttle/sibuk) atau tidak ada orang.
  Future<ArBodyPose?> processCameraImage(
    CameraImage image, {
    required int sensorOrientation,
    required bool isFrontCamera,
  }) async {
    if (_disposed || kIsWeb || _detector == null) return null;
    if (_isBusy) return null;
    if (_frameClock.elapsed < minInterval) return null;

    _isBusy = true;
    _frameClock
      ..reset()
      ..start();

    try {
      final inputImage = _buildInputImage(image, sensorOrientation);
      if (inputImage == null) return null;

      final poses = await _detector.processImage(inputImage);
      if (_disposed || poses.isEmpty) return null;

      final pose = poses.first;
      Offset? readLandmark(PoseLandmarkType type) {
        final lm = pose.landmarks[type];
        if (lm == null || lm.likelihood < minConfidence) return null;
        return normalizeMlKitPoint(
          rawX: lm.x,
          rawY: lm.y,
          imageWidth: image.width.toDouble(),
          imageHeight: image.height.toDouble(),
          rotationDegrees: sensorOrientation,
          isFrontCamera: isFrontCamera,
        );
      }

      final rawBody = ArBodyPose(
        nose: readLandmark(PoseLandmarkType.nose),
        leftEye: readLandmark(PoseLandmarkType.leftEye),
        rightEye: readLandmark(PoseLandmarkType.rightEye),
        leftEar: readLandmark(PoseLandmarkType.leftEar),
        rightEar: readLandmark(PoseLandmarkType.rightEar),
        leftShoulder: readLandmark(PoseLandmarkType.leftShoulder),
        rightShoulder: readLandmark(PoseLandmarkType.rightShoulder),
        leftElbow: readLandmark(PoseLandmarkType.leftElbow),
        rightElbow: readLandmark(PoseLandmarkType.rightElbow),
        leftWrist: readLandmark(PoseLandmarkType.leftWrist),
        rightWrist: readLandmark(PoseLandmarkType.rightWrist),
        leftHip: readLandmark(PoseLandmarkType.leftHip),
        rightHip: readLandmark(PoseLandmarkType.rightHip),
        leftKnee: readLandmark(PoseLandmarkType.leftKnee),
        rightKnee: readLandmark(PoseLandmarkType.rightKnee),
        leftAnkle: readLandmark(PoseLandmarkType.leftAnkle),
        rightAnkle: readLandmark(PoseLandmarkType.rightAnkle),
      );

      if (!rawBody.hasTorso && !rawBody.hasHead) return null;
      return _smoother.smooth(rawBody);
    } catch (e) {
      debugPrint('ArPoseTracker frame skipped safely: $e');
      return null;
    } finally {
      _isBusy = false;
    }
  }

  InputImage? _buildInputImage(CameraImage image, int sensorOrientation) {
    final rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    if (rotation == null) return null;

    if (image.planes.isEmpty) return null;

    // iOS BGRA8888 (single plane)
    if (image.format.group == ImageFormatGroup.bgra8888) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.bgra8888,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    // Android single-plane NV21
    if (image.format.group == ImageFormatGroup.nv21 && image.planes.length == 1) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    // Android CameraX 3-plane YUV_420_888 -> konversi aman ke NV21
    if (image.planes.length >= 3) {
      final yPlane = image.planes[0];
      final uPlane = image.planes[1];
      final vPlane = image.planes[2];
      final nv21Bytes = yuv420ToNv21(
        width: image.width,
        height: image.height,
        yBytes: yPlane.bytes,
        yRowStride: yPlane.bytesPerRow,
        uBytes: uPlane.bytes,
        vBytes: vPlane.bytes,
        uvRowStride: uPlane.bytesPerRow,
        uvPixelStride: uPlane.bytesPerPixel ?? 1,
      );
      return InputImage.fromBytes(
        bytes: nv21Bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: image.width,
        ),
      );
    }

    return null;
  }

  Future<void> dispose() async {
    _disposed = true;
    try {
      await _detector?.close();
    } catch (_) {}
  }
}
