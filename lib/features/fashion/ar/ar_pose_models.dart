import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../models/javanese_clothing_models.dart';

/// Slot lapisan pakaian adat pada mode Kamera AR Langsung.
enum ArGarmentSlot {
  headwear('Kepala'),
  upperBody('Atasan'),
  lowerBody('Jarik'),
  chestAccessory('Bros');

  const ArGarmentSlot(this.label);
  final String label;
}

/// Konfigurasi pemasangan (rigging) AR untuk satu item busana Javara.
class ArGarmentRigConfig {
  const ArGarmentRigConfig({
    required this.itemId,
    required this.slot,
    required this.assetPath,
    this.isBatikSwatch = false,
    this.widthScale = 1.0,
    this.heightScale = 1.0,
    this.verticalOffsetRatio = 0.0,
  });

  final String itemId;
  final ArGarmentSlot slot;
  final String assetPath;
  final bool isBatikSwatch;
  final double widthScale;
  final double heightScale;
  final double verticalOffsetRatio;

  /// Peta seluruh item katalog yang siap dipakai pada Kamera AR Langsung (15 item).
  static const Map<String, ArGarmentRigConfig> registry = {
    // 6 Busana Atasan (cutout PNG transparan bebas hanger)
    'beskap_landhung_solo': ArGarmentRigConfig(
      itemId: 'beskap_landhung_solo',
      slot: ArGarmentSlot.upperBody,
      assetPath: 'assets/ar_garments/beskap_landhung_solo.png',
      widthScale: 1.48,
      heightScale: 1.18,
      verticalOffsetRatio: -0.10,
    ),
    'beskap_sikepan_beludru_emas': ArGarmentRigConfig(
      itemId: 'beskap_sikepan_beludru_emas',
      slot: ArGarmentSlot.upperBody,
      assetPath: 'assets/ar_garments/beskap_sikepan_beludru_emas.png',
      widthScale: 1.48,
      heightScale: 1.18,
      verticalOffsetRatio: -0.10,
    ),
    'surjan_lurik_klaten': ArGarmentRigConfig(
      itemId: 'surjan_lurik_klaten',
      slot: ArGarmentSlot.upperBody,
      assetPath: 'assets/ar_garments/surjan_lurik_klaten.png',
      widthScale: 1.50,
      heightScale: 1.22,
      verticalOffsetRatio: -0.10,
    ),
    'surjan_ontrokusumo_sutra': ArGarmentRigConfig(
      itemId: 'surjan_ontrokusumo_sutra',
      slot: ArGarmentSlot.upperBody,
      assetPath: 'assets/ar_garments/surjan_ontrokusumo_sutra.png',
      widthScale: 1.50,
      heightScale: 1.20,
      verticalOffsetRatio: -0.10,
    ),
    'kebaya_kartini_beludru_jepara': ArGarmentRigConfig(
      itemId: 'kebaya_kartini_beludru_jepara',
      slot: ArGarmentSlot.upperBody,
      assetPath: 'assets/ar_garments/kebaya_kartini_beludru_jepara.png',
      widthScale: 1.44,
      heightScale: 1.28,
      verticalOffsetRatio: -0.08,
    ),
    'kebaya_kutubaru_beludru_solo': ArGarmentRigConfig(
      itemId: 'kebaya_kutubaru_beludru_solo',
      slot: ArGarmentSlot.upperBody,
      assetPath: 'assets/ar_garments/kebaya_kutubaru_beludru_solo.png',
      widthScale: 1.44,
      heightScale: 1.28,
      verticalOffsetRatio: -0.08,
    ),

    // 3 Penutup Kepala Frontal
    'kuluk_kanigaran_solo': ArGarmentRigConfig(
      itemId: 'kuluk_kanigaran_solo',
      slot: ArGarmentSlot.headwear,
      assetPath: 'assets/ar_garments/kuluk_kanigaran_solo.png',
      widthScale: 1.22,
      heightScale: 1.15,
      verticalOffsetRatio: -0.68,
    ),
    'blangkon_banyumasan_wirasaba': ArGarmentRigConfig(
      itemId: 'blangkon_banyumasan_wirasaba',
      slot: ArGarmentSlot.headwear,
      assetPath: 'assets/ar_garments/blangkon_banyumasan_wirasaba.png',
      widthScale: 1.28,
      heightScale: 0.92,
      verticalOffsetRatio: -0.52,
    ),
    'blangkon_surakarta_parang': ArGarmentRigConfig(
      itemId: 'blangkon_surakarta_parang',
      slot: ArGarmentSlot.headwear,
      assetPath: 'assets/ar_garments/blangkon_surakarta_parang.png',
      widthScale: 1.28,
      heightScale: 0.92,
      verticalOffsetRatio: -0.52,
    ),

    // 1 Perhiasan Dada
    'bros_rodha_kalung_ulur_putri': ArGarmentRigConfig(
      itemId: 'bros_rodha_kalung_ulur_putri',
      slot: ArGarmentSlot.chestAccessory,
      assetPath: 'assets/ar_garments/bros_rodha_kalung_ulur_putri.png',
      widthScale: 0.44,
      heightScale: 0.56,
      verticalOffsetRatio: 0.12,
    ),

    // 5 Kain Jarik Batik (dipetakan prosedural ke mesh bawahan)
    'jarik_batik_parang_barong_solo': ArGarmentRigConfig(
      itemId: 'jarik_batik_parang_barong_solo',
      slot: ArGarmentSlot.lowerBody,
      assetPath: 'assets/images/batik/batik_parang_barong.jpg',
      isBatikSwatch: true,
    ),
    'jarik_batik_sidomukti_solo': ArGarmentRigConfig(
      itemId: 'jarik_batik_sidomukti_solo',
      slot: ArGarmentSlot.lowerBody,
      assetPath: 'assets/images/batik/batik_sidomukti.jpg',
      isBatikSwatch: true,
    ),
    'jarik_batik_truntum_solo': ArGarmentRigConfig(
      itemId: 'jarik_batik_truntum_solo',
      slot: ArGarmentSlot.lowerBody,
      assetPath: 'assets/images/batik/batik_truntum.jpg',
      isBatikSwatch: true,
    ),
    'jarik_batik_kawung_picis': ArGarmentRigConfig(
      itemId: 'jarik_batik_kawung_picis',
      slot: ArGarmentSlot.lowerBody,
      assetPath: 'assets/images/batik/batik_kawung_picis.jpg',
      isBatikSwatch: true,
    ),
    'jarik_batik_buketan_pekalongan': ArGarmentRigConfig(
      itemId: 'jarik_batik_buketan_pekalongan',
      slot: ArGarmentSlot.lowerBody,
      assetPath: 'assets/images/batik/batik_buketan_pekalongan.jpg',
      isBatikSwatch: true,
    ),
  };

  static ArGarmentRigConfig? forItem(ClothingItem item) => registry[item.id];
  static bool isSupported(ClothingItem item) => registry.containsKey(item.id);
}

/// Landmark tubuh & kepala ternormalisasi `[0..1]` pada ruang tampilan potret
/// (sudah dikoreksi rotasi sensor & pencerminan kamera depan).
class ArBodyPose {
  const ArBodyPose({
    this.nose,
    this.leftEye,
    this.rightEye,
    this.leftEar,
    this.rightEar,
    this.leftShoulder,
    this.rightShoulder,
    this.leftElbow,
    this.rightElbow,
    this.leftWrist,
    this.rightWrist,
    this.leftHip,
    this.rightHip,
    this.leftKnee,
    this.rightKnee,
    this.leftAnkle,
    this.rightAnkle,
  });

  final Offset? nose;
  final Offset? leftEye;
  final Offset? rightEye;
  final Offset? leftEar;
  final Offset? rightEar;
  final Offset? leftShoulder;
  final Offset? rightShoulder;
  final Offset? leftElbow;
  final Offset? rightElbow;
  final Offset? leftWrist;
  final Offset? rightWrist;
  final Offset? leftHip;
  final Offset? rightHip;
  final Offset? leftKnee;
  final Offset? rightKnee;
  final Offset? leftAnkle;
  final Offset? rightAnkle;

  bool get hasTorso => leftShoulder != null && rightShoulder != null;
  bool get hasHead =>
      nose != null &&
      ((leftEar != null && rightEar != null) ||
          (leftEye != null && rightEye != null));
  bool get hasHips => leftHip != null && rightHip != null;

  /// Pose berdiri proporsional default (dipakai untuk pratinjau fallback pada
  /// perangkat tanpa ML Kit seperti Chrome Web).
  static const ArBodyPose defaultStudioPose = ArBodyPose(
    nose: Offset(0.50, 0.22),
    leftEye: Offset(0.46, 0.205),
    rightEye: Offset(0.54, 0.205),
    leftEar: Offset(0.41, 0.215),
    rightEar: Offset(0.59, 0.215),
    leftShoulder: Offset(0.35, 0.35),
    rightShoulder: Offset(0.65, 0.35),
    leftElbow: Offset(0.31, 0.50),
    rightElbow: Offset(0.69, 0.50),
    leftWrist: Offset(0.33, 0.63),
    rightWrist: Offset(0.67, 0.63),
    leftHip: Offset(0.40, 0.60),
    rightHip: Offset(0.60, 0.60),
    leftKnee: Offset(0.41, 0.79),
    rightKnee: Offset(0.59, 0.79),
    leftAnkle: Offset(0.42, 0.94),
    rightAnkle: Offset(0.58, 0.94),
  );
}

/// Filter low-pass (EMA) agar posisi busana AR mulus dan tidak bergetar.
class ArPoseSmoother {
  ArPoseSmoother({this.alpha = 0.34, this.snapThreshold = 0.24});

  final double alpha;
  final double snapThreshold;
  ArBodyPose? _last;

  void reset() => _last = null;

  ArBodyPose smooth(ArBodyPose next) {
    final prev = _last;
    if (prev == null) {
      _last = next;
      return next;
    }

    Offset? lerpPoint(Offset? a, Offset? b) {
      if (b == null) return null;
      if (a == null) return b;
      if ((b - a).distance > snapThreshold) return b;
      return Offset(
        a.dx + (b.dx - a.dx) * alpha,
        a.dy + (b.dy - a.dy) * alpha,
      );
    }

    final result = ArBodyPose(
      nose: lerpPoint(prev.nose, next.nose),
      leftEye: lerpPoint(prev.leftEye, next.leftEye),
      rightEye: lerpPoint(prev.rightEye, next.rightEye),
      leftEar: lerpPoint(prev.leftEar, next.leftEar),
      rightEar: lerpPoint(prev.rightEar, next.rightEar),
      leftShoulder: lerpPoint(prev.leftShoulder, next.leftShoulder),
      rightShoulder: lerpPoint(prev.rightShoulder, next.rightShoulder),
      leftElbow: lerpPoint(prev.leftElbow, next.leftElbow),
      rightElbow: lerpPoint(prev.rightElbow, next.rightElbow),
      leftWrist: lerpPoint(prev.leftWrist, next.leftWrist),
      rightWrist: lerpPoint(prev.rightWrist, next.rightWrist),
      leftHip: lerpPoint(prev.leftHip, next.leftHip),
      rightHip: lerpPoint(prev.rightHip, next.rightHip),
      leftKnee: lerpPoint(prev.leftKnee, next.leftKnee),
      rightKnee: lerpPoint(prev.rightKnee, next.rightKnee),
      leftAnkle: lerpPoint(prev.leftAnkle, next.leftAnkle),
      rightAnkle: lerpPoint(prev.rightAnkle, next.rightAnkle),
    );
    _last = result;
    return result;
  }
}

/// Konversi aman 3-plane Android CameraX `YUV_420_888` menjadi buffer NV21
/// (Y plane diikuti pasangan VU interleaved) yang dibutuhkan Google ML Kit.
///
/// Menangani `bytesPerRow` (row stride) dan `bytesPerPixel` (pixel stride)
/// sembarang tanpa risiko `RangeError` pada berbagai chipset Android.
Uint8List yuv420ToNv21({
  required int width,
  required int height,
  required Uint8List yBytes,
  required int yRowStride,
  required Uint8List uBytes,
  required Uint8List vBytes,
  required int uvRowStride,
  required int uvPixelStride,
}) {
  final ySize = width * height;
  final uvWidth = (width + 1) >> 1;
  final uvHeight = (height + 1) >> 1;
  final nv21 = Uint8List(ySize + uvWidth * uvHeight * 2);

  // 1. Salin plane Y
  var outOffset = 0;
  for (var row = 0; row < height; row++) {
    final rowStart = row * yRowStride;
    final safeRowEnd = math.min(rowStart + width, yBytes.length);
    final copyLen = math.max(0, safeRowEnd - rowStart);
    if (copyLen > 0) {
      nv21.setRange(outOffset, outOffset + copyLen, yBytes, rowStart);
    }
    outOffset += width;
  }

  // 2. Interleave V lalu U (format NV21)
  var uvOut = ySize;
  final pixelStep = math.max(1, uvPixelStride);
  for (var row = 0; row < uvHeight; row++) {
    final uvRowStart = row * uvRowStride;
    for (var col = 0; col < uvWidth; col++) {
      final idx = uvRowStart + col * pixelStep;
      nv21[uvOut++] = idx < vBytes.length ? vBytes[idx] : 128;
      nv21[uvOut++] = idx < uBytes.length ? uBytes[idx] : 128;
    }
  }

  return nv21;
}

/// Menormalkan koordinat piksel mentah dari ML Kit menjadi `[0..1]` dalam
/// ruang tampilan kamera (`sensorOrientation` + cermin kamera depan).
Offset normalizeMlKitPoint({
  required double rawX,
  required double rawY,
  required double imageWidth,
  required double imageHeight,
  required int rotationDegrees,
  required bool isFrontCamera,
}) {
  final isRotated = rotationDegrees == 90 || rotationDegrees == 270;
  final effectiveWidth = isRotated ? imageHeight : imageWidth;
  final effectiveHeight = isRotated ? imageWidth : imageHeight;

  double nx = effectiveWidth > 0 ? (rawX / effectiveWidth) : 0.5;
  double ny = effectiveHeight > 0 ? (rawY / effectiveHeight) : 0.5;

  if (isFrontCamera) {
    nx = 1.0 - nx;
  }

  return Offset(nx.clamp(-0.25, 1.25), ny.clamp(-0.25, 1.25));
}
