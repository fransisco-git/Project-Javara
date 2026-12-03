import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'ar_pose_models.dart';

/// Lapisan terurai untuk satu item AR yang siap digambar di atas kanvas kamera.
class LoadedArLayer {
  const LoadedArLayer({
    required this.config,
    required this.image,
  });

  final ArGarmentRigConfig config;
  final ui.Image image;
}

/// Painter AR multi-lapisan busana adat Jawa Tengah (Jarik -> Atasan -> Bros -> Kepala).
///
/// - Jarik Batik dirender menggunakan mesh trapesium silindris (`Canvas.drawVertices`)
///   lengkap dengan lipatan bayangan *wiru* vertikal di tengah.
/// - Atasan (Beskap, Kebaya, Surjan) dipisah menjadi zona badan tengah + lengan
///   kiri & kanan terartikulasi mengikuti vektor bahu -> siku.
/// - Penutup Kepala & Bros mengikuti sudut kemiringan kepala & bahu secara halus.
class ArGarmentOverlayPainter extends CustomPainter {
  const ArGarmentOverlayPainter({
    required this.pose,
    this.headwearLayer,
    this.upperBodyLayer,
    this.lowerBodyLayer,
    this.chestAccessoryLayer,
    this.showFramingGuideWhenIdle = true,
  });

  final ArBodyPose? pose;
  final LoadedArLayer? headwearLayer;
  final LoadedArLayer? upperBodyLayer;
  final LoadedArLayer? lowerBodyLayer;
  final LoadedArLayer? chestAccessoryLayer;
  final bool showFramingGuideWhenIdle;

  @override
  void paint(Canvas canvas, Size size) {
    final activePose = pose;
    if (activePose == null) {
      if (showFramingGuideWhenIdle) {
        _drawEditorialFramingGuide(canvas, size);
      }
      return;
    }

    // Urutan berpakaian adat Jawa yang autentik (belakang -> depan):
    // 1. Jarik Batik (bawahan)
    if (lowerBodyLayer != null) {
      _drawBatikJarik(canvas, size, activePose, lowerBodyLayer!);
    }

    // 2. Busana Atasan (badan + lengan terartikulasi)
    if (upperBodyLayer != null) {
      _drawArticulatedUpperBody(canvas, size, activePose, upperBodyLayer!);
    }

    // 3. Perhiasan Dada (Bros Rodha & Kalung Ulur)
    if (chestAccessoryLayer != null) {
      _drawChestAccessory(canvas, size, activePose, chestAccessoryLayer!);
    }

    // 4. Penutup Kepala (Blangkon / Kuluk Kanigaran)
    if (headwearLayer != null) {
      _drawHeadwear(canvas, size, activePose, headwearLayer!);
    }
  }

  Offset _toCanvas(Offset normalized, Size size) =>
      Offset(normalized.dx * size.width, normalized.dy * size.height);

  void _drawBatikJarik(
    Canvas canvas,
    Size size,
    ArBodyPose body,
    LoadedArLayer layer,
  ) {
    Offset? leftHip = body.leftHip != null ? _toCanvas(body.leftHip!, size) : null;
    Offset? rightHip = body.rightHip != null ? _toCanvas(body.rightHip!, size) : null;

    // Jika pinggul belum terlihat penuh, ekstrapolasi dari bahu secara proporsional
    if ((leftHip == null || rightHip == null) && body.hasTorso) {
      final ls = _toCanvas(body.leftShoulder!, size);
      final rs = _toCanvas(body.rightShoulder!, size);
      final shoulderVec = rs - ls;
      final shoulderWidth = shoulderVec.distance;
      final downNormal = Offset(-shoulderVec.dy, shoulderVec.dx) /
          math.max(1.0, shoulderWidth);
      final downDir = downNormal.dy >= 0 ? downNormal : -downNormal;
      final torsoLen = shoulderWidth * 1.38;
      final centerShoulder = (ls + rs) / 2;
      final hipCenter = centerShoulder + downDir * torsoLen;
      final halfHip = shoulderVec * 0.42;
      leftHip = hipCenter - halfHip;
      rightHip = hipCenter + halfHip;
    }

    if (leftHip == null || rightHip == null) return;

    // Pastikan leftHip berada di sisi kiri layar agar orientasi kain rapi
    if (leftHip.dx > rightHip.dx) {
      final tmp = leftHip;
      leftHip = rightHip;
      rightHip = tmp;
    }

    final hipVec = rightHip - leftHip;
    final hipWidth = math.max(36.0, hipVec.distance);
    final hipCenter = (leftHip + rightHip) / 2;

    Offset? leftBottom = body.leftAnkle != null
        ? _toCanvas(body.leftAnkle!, size)
        : (body.leftKnee != null ? _toCanvas(body.leftKnee!, size) : null);
    Offset? rightBottom = body.rightAnkle != null
        ? _toCanvas(body.rightAnkle!, size)
        : (body.rightKnee != null ? _toCanvas(body.rightKnee!, size) : null);

    final jarikHeight = (leftBottom != null && rightBottom != null)
        ? math.max(
            hipWidth * 1.45,
            ((leftBottom.dy + rightBottom.dy) / 2) - hipCenter.dy,
          )
        : hipWidth * 2.15;

    final topHalfW = hipWidth * 0.72;
    final botHalfW = hipWidth * 0.64;

    final topLeft = Offset(hipCenter.dx - topHalfW, hipCenter.dy - hipWidth * 0.08);
    final topRight = Offset(hipCenter.dx + topHalfW, hipCenter.dy - hipWidth * 0.08);
    final botLeft = Offset(hipCenter.dx - botHalfW, hipCenter.dy + jarikHeight);
    final botRight = Offset(hipCenter.dx + botHalfW, hipCenter.dy + jarikHeight);

    final img = layer.image;
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();

    final vertices = ui.Vertices(
      VertexMode.triangles,
      [topLeft, topRight, botRight, botLeft],
      textureCoordinates: [
        const Offset(0, 0),
        Offset(iw, 0),
        Offset(iw, ih),
        Offset(0, ih),
      ],
      indices: [0, 1, 2, 0, 2, 3],
    );

    final shader = ImageShader(
      img,
      TileMode.repeated,
      TileMode.repeated,
      Matrix4.identity().storage,
    );

    canvas.save();
    final jarikPath = Path()
      ..moveTo(topLeft.dx, topLeft.dy)
      ..lineTo(topRight.dx, topRight.dy)
      ..lineTo(botRight.dx, botRight.dy)
      ..lineTo(botLeft.dx, botLeft.dy)
      ..close();
    canvas.clipPath(jarikPath);

    canvas.drawVertices(
      vertices,
      BlendMode.srcOver,
      Paint()
        ..shader = shader
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true,
    );

    // Bayangan silindris halus kiri-kanan + lipatan wiru di tengah kain jarik
    final jarikRect = jarikPath.getBounds();
    final cylinderShade = Paint()
      ..shader = ui.Gradient.linear(
        jarikRect.centerLeft,
        jarikRect.centerRight,
        const [
          Color(0x52000000),
          Color(0x00000000),
          Color(0x28000000),
          Color(0x00000000),
          Color(0x52000000),
        ],
        const [0.0, 0.24, 0.50, 0.76, 1.0],
      );
    canvas.drawRect(jarikRect, cylinderShade);

    // Garis wiru tipis khas jarik Solo/Yogya
    final wiruX = hipCenter.dx;
    canvas.drawLine(
      Offset(wiruX, jarikRect.top),
      Offset(wiruX, jarikRect.bottom),
      Paint()
        ..color = const Color(0x44FAF6EE)
        ..strokeWidth = 1.6,
    );
    canvas.restore();
  }

  void _drawArticulatedUpperBody(
    Canvas canvas,
    Size size,
    ArBodyPose body,
    LoadedArLayer layer,
  ) {
    if (!body.hasTorso) return;

    var leftS = _toCanvas(body.leftShoulder!, size);
    var rightS = _toCanvas(body.rightShoulder!, size);
    var leftE = body.leftElbow != null ? _toCanvas(body.leftElbow!, size) : null;
    var rightE = body.rightElbow != null ? _toCanvas(body.rightElbow!, size) : null;
    var leftW = body.leftWrist != null ? _toCanvas(body.leftWrist!, size) : null;
    var rightW = body.rightWrist != null ? _toCanvas(body.rightWrist!, size) : null;
    var leftH = body.leftHip != null ? _toCanvas(body.leftHip!, size) : null;
    var rightH = body.rightHip != null ? _toCanvas(body.rightHip!, size) : null;

    // Pastikan sisi kiri/kanan sesuai layar (karena kamera depan dicerminkan)
    if (leftS.dx > rightS.dx) {
      final tmpS = leftS;
      leftS = rightS;
      rightS = tmpS;
      final tmpE = leftE;
      leftE = rightE;
      rightE = tmpE;
      final tmpW = leftW;
      leftW = rightW;
      rightW = tmpW;
      final tmpH = leftH;
      leftH = rightH;
      rightH = tmpH;
    }

    final shoulderVec = rightS - leftS;
    final shoulderWidth = math.max(36.0, shoulderVec.distance);
    final torsoAngle = math.atan2(shoulderVec.dy, shoulderVec.dx);
    final shoulderCenter = (leftS + rightS) / 2;

    final torsoHeight = (leftH != null && rightH != null)
        ? math.max(
            shoulderWidth * 1.15,
            (((leftH + rightH) / 2) - shoulderCenter).distance,
          )
        : shoulderWidth * 1.42;

    final img = layer.image;
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();
    final cfg = layer.config;

    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true;

    // Jika siku terdeteksi di kedua sisi, pisah zona lengan + badan agar lengan mengikuti gerakan
    final hasArticulatedArms = leftE != null && rightE != null;
    if (!hasArticulatedArms) {
      final drawW = shoulderWidth * cfg.widthScale;
      final drawH = torsoHeight * cfg.heightScale;
      canvas.save();
      canvas.translate(shoulderCenter.dx, shoulderCenter.dy);
      canvas.rotate(torsoAngle);
      final dst = Rect.fromLTWH(
        -drawW / 2,
        drawH * cfg.verticalOffsetRatio,
        drawW,
        drawH,
      );
      canvas.drawImageRect(img, Rect.fromLTWH(0, 0, iw, ih), dst, paint);
      canvas.restore();
      return;
    }

    // 1. Lengan Kiri (0%..24% lebar cutout PNG)
    _drawSleeveSegment(
      canvas: canvas,
      image: img,
      srcRect: Rect.fromLTWH(0, 0, iw * 0.26, ih),
      shoulder: leftS,
      elbow: leftE,
      wrist: leftW,
      sleeveWidth: shoulderWidth * 0.36,
      paint: paint,
    );

    // 2. Lengan Kanan (76%..100% lebar cutout PNG)
    _drawSleeveSegment(
      canvas: canvas,
      image: img,
      srcRect: Rect.fromLTWH(iw * 0.74, 0, iw * 0.26, ih),
      shoulder: rightS,
      elbow: rightE,
      wrist: rightW,
      sleeveWidth: shoulderWidth * 0.36,
      paint: paint,
    );

    // 3. Badan Tengah / Torso (22%..78% lebar cutout PNG, overlap halus 2% dengan bahu)
    final torsoDrawW = shoulderWidth * 1.06;
    final torsoDrawH = torsoHeight * cfg.heightScale;
    canvas.save();
    canvas.translate(shoulderCenter.dx, shoulderCenter.dy);
    canvas.rotate(torsoAngle);
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(iw * 0.22, 0, iw * 0.56, ih),
      Rect.fromLTWH(
        -torsoDrawW / 2,
        torsoDrawH * cfg.verticalOffsetRatio,
        torsoDrawW,
        torsoDrawH,
      ),
      paint,
    );
    canvas.restore();
  }

  void _drawSleeveSegment({
    required Canvas canvas,
    required ui.Image image,
    required Rect srcRect,
    required Offset shoulder,
    required Offset elbow,
    required Offset? wrist,
    required double sleeveWidth,
    required Paint paint,
  }) {
    final targetEnd = wrist ?? (shoulder + (elbow - shoulder) * 1.75);
    final armVec = targetEnd - shoulder;
    final armLength = math.max(sleeveWidth * 1.4, armVec.distance * 1.08);
    // Sudut lengan relatif terhadap sumbu vertikal ke bawah (+pi/2)
    final angle = math.atan2(armVec.dy, armVec.dx) - (math.pi / 2);

    canvas.save();
    canvas.translate(shoulder.dx, shoulder.dy);
    canvas.rotate(angle);
    canvas.drawImageRect(
      image,
      srcRect,
      Rect.fromLTWH(
        -sleeveWidth * 0.5,
        -sleeveWidth * 0.16,
        sleeveWidth,
        armLength,
      ),
      paint,
    );
    canvas.restore();
  }

  void _drawChestAccessory(
    Canvas canvas,
    Size size,
    ArBodyPose body,
    LoadedArLayer layer,
  ) {
    if (!body.hasTorso) return;

    var leftS = _toCanvas(body.leftShoulder!, size);
    var rightS = _toCanvas(body.rightShoulder!, size);
    if (leftS.dx > rightS.dx) {
      final tmp = leftS;
      leftS = rightS;
      rightS = tmp;
    }

    final shoulderVec = rightS - leftS;
    final shoulderWidth = math.max(36.0, shoulderVec.distance);
    final angle = math.atan2(shoulderVec.dy, shoulderVec.dx);
    final center = (leftS + rightS) / 2;

    final img = layer.image;
    final aspect = img.height / math.max(1, img.width);
    final drawW = shoulderWidth * layer.config.widthScale;
    final drawH = drawW * aspect;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(
        -drawW / 2,
        shoulderWidth * layer.config.verticalOffsetRatio,
        drawW,
        drawH,
      ),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  void _drawHeadwear(
    Canvas canvas,
    Size size,
    ArBodyPose body,
    LoadedArLayer layer,
  ) {
    if (!body.hasHead) return;

    final nose = _toCanvas(body.nose!, size);
    Offset? leftRef = body.leftEar != null
        ? _toCanvas(body.leftEar!, size)
        : (body.leftEye != null ? _toCanvas(body.leftEye!, size) : null);
    Offset? rightRef = body.rightEar != null
        ? _toCanvas(body.rightEar!, size)
        : (body.rightEye != null ? _toCanvas(body.rightEye!, size) : null);
    if (leftRef == null || rightRef == null) return;

    if (leftRef.dx > rightRef.dx) {
      final tmp = leftRef;
      leftRef = rightRef;
      rightRef = tmp;
    }

    final usedEyesOnly = body.leftEar == null || body.rightEar == null;
    final refVec = rightRef - leftRef;
    final rawSpan = math.max(24.0, refVec.distance);
    final headWidth = usedEyesOnly ? rawSpan * 2.15 : rawSpan * 1.15;
    final headAngle = math.atan2(refVec.dy, refVec.dx);
    final headCenter = Offset(
      (leftRef.dx + rightRef.dx) / 2,
      (leftRef.dy + rightRef.dy + nose.dy) / 3,
    );

    final img = layer.image;
    final aspect = img.height / math.max(1, img.width);
    final drawW = headWidth * layer.config.widthScale;
    final drawH = drawW * aspect * layer.config.heightScale;

    canvas.save();
    canvas.translate(headCenter.dx, headCenter.dy);
    canvas.rotate(headAngle);
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(
        -drawW / 2,
        drawH * layer.config.verticalOffsetRatio - (headWidth * 0.26),
        drawW,
        drawH,
      ),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  void _drawEditorialFramingGuide(Canvas canvas, Size size) {
    final guidePaint = Paint()
      ..color = const Color(0x66FAF8F5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final cx = size.width * 0.5;
    final headR = size.width * 0.11;
    final headCy = size.height * 0.22;

    canvas.drawCircle(Offset(cx, headCy), headR, guidePaint);

    final shoulderPath = Path()
      ..moveTo(cx - size.width * 0.25, size.height * 0.56)
      ..quadraticBezierTo(
        cx - size.width * 0.24,
        size.height * 0.36,
        cx - size.width * 0.10,
        size.height * 0.34,
      )
      ..lineTo(cx + size.width * 0.10, size.height * 0.34)
      ..quadraticBezierTo(
        cx + size.width * 0.24,
        size.height * 0.36,
        cx + size.width * 0.25,
        size.height * 0.56,
      );
    canvas.drawPath(shoulderPath, guidePaint);
  }

  @override
  bool shouldRepaint(covariant ArGarmentOverlayPainter oldDelegate) {
    return oldDelegate.pose != pose ||
        oldDelegate.headwearLayer != headwearLayer ||
        oldDelegate.upperBodyLayer != upperBodyLayer ||
        oldDelegate.lowerBodyLayer != lowerBodyLayer ||
        oldDelegate.chestAccessoryLayer != chestAccessoryLayer ||
        oldDelegate.showFramingGuideWhenIdle != showFramingGuideWhenIdle;
  }
}
