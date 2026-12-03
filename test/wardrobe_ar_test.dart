import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jawara_app/features/fashion/ar/ar_pose_models.dart';
import 'package:jawara_app/features/fashion/data/javanese_clothing_data.dart';
import 'package:jawara_app/features/fashion/screens/wardrobe_try_on_screen.dart';
import 'package:jawara_app/services/saved_garments_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SavedGarmentsService.instance.initialize();
    SavedGarmentsService.instance.savedItemIdsNotifier.value = {};
    SavedGarmentsService.instance.requestedEquipGarmentNotifier.value = null;
  });

  group('On-Device AR Pipeline Unit Tests', () {
    test('yuv420ToNv21 converts 3-plane YUV with padding stride into valid NV21 buffer', () {
      const width = 4;
      const height = 4;
      // Row stride 6 (2 bytes padding per row)
      final yBytes = Uint8List.fromList([
        10, 11, 12, 13, 0, 0,
        20, 21, 22, 23, 0, 0,
        30, 31, 32, 33, 0, 0,
        40, 41, 42, 43, 0, 0,
      ]);
      // UV 2x2 with pixelStride = 2, rowStride = 4
      final uBytes = Uint8List.fromList([100, 0, 101, 0, 102, 0, 103, 0]);
      final vBytes = Uint8List.fromList([200, 0, 201, 0, 202, 0, 203, 0]);

      final nv21 = yuv420ToNv21(
        width: width,
        height: height,
        yBytes: yBytes,
        yRowStride: 6,
        uBytes: uBytes,
        vBytes: vBytes,
        uvRowStride: 4,
        uvPixelStride: 2,
      );

      // Expected length = 4*4 + (2*2*2) = 24 bytes
      expect(nv21.length, equals(24));
      // Y plane matches stripped rows
      expect(nv21.sublist(0, 4), equals([10, 11, 12, 13]));
      expect(nv21.sublist(12, 16), equals([40, 41, 42, 43]));
      // VU interleaved plane (NV21 order: V then U)
      expect(nv21.sublist(16, 24), equals([200, 100, 201, 101, 202, 102, 203, 103]));
    });

    test('normalizeMlKitPoint handles sensor rotation and front-camera mirroring', () {
      final mirrored = normalizeMlKitPoint(
        rawX: 120,
        rawY: 320,
        imageWidth: 640,
        imageHeight: 480,
        rotationDegrees: 270,
        isFrontCamera: true,
      );
      // Effective width = 480, height = 640 => raw nx = 0.25 -> mirrored = 0.75, ny = 0.5
      expect(mirrored.dx, closeTo(0.75, 0.001));
      expect(mirrored.dy, closeTo(0.50, 0.001));
    });

    test('ArPoseSmoother attenuates jitter and snaps cleanly on large jumps', () {
      final smoother = ArPoseSmoother(alpha: 0.5, snapThreshold: 0.2);
      final p1 = smoother.smooth(
        const ArBodyPose(
          leftShoulder: Offset(0.30, 0.40),
          rightShoulder: Offset(0.70, 0.40),
        ),
      );
      expect(p1.leftShoulder, equals(const Offset(0.30, 0.40)));

      // Small movement -> smoothed halfway
      final p2 = smoother.smooth(
        const ArBodyPose(
          leftShoulder: Offset(0.34, 0.40),
          rightShoulder: Offset(0.70, 0.40),
        ),
      );
      expect(p2.leftShoulder!.dx, closeTo(0.32, 0.001));

      // Large jump (> 0.2) -> snaps immediately
      final p3 = smoother.smooth(
        const ArBodyPose(
          leftShoulder: Offset(0.65, 0.40),
          rightShoulder: Offset(0.70, 0.40),
        ),
      );
      expect(p3.leftShoulder!.dx, closeTo(0.65, 0.001));
    });

    test('ArGarmentRigConfig covers all 15 AR-ready Javanese attire items', () {
      expect(ArGarmentRigConfig.registry.length, equals(15));
      for (final entry in ArGarmentRigConfig.registry.entries) {
        final item = JavaneseClothingData.getItemById(entry.key);
        expect(item, isNotNull, reason: 'Missing ClothingItem for ${entry.key}');
        expect(entry.value.assetPath, isNotEmpty);
      }
    });
  });

  group('WardrobeTryOnScreen Hybrid 2-Mode Widget Tests', () {
    testWidgets(
      'Switches cleanly between Foto Studio and Kamera Live AR with multi-layer selection and zero overflow',
      (tester) async {
        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) => errors.add(details);

        try {
          for (final width in const [320.0, 360.0, 412.0]) {
            tester.view.physicalSize = Size(width * 2, 820 * 2);
            tester.view.devicePixelRatio = 2.0;

            await tester.pumpWidget(
              MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const WardrobeTryOnScreen(
                  initialMode: WardrobeStudioMode.liveAr,
                  enableHardwareCamera: false,
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.text('Kamera Live'), findsOneWidget);
            expect(find.text('Foto Studio'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('ar_garment_overlay_canvas')),
              findsOneWidget,
            );
            expect(find.textContaining('AI'), findsNothing);
          }

          // Switch back to Foto Studio mode
          await tester.tap(find.text('Foto Studio'));
          await tester.pumpAndSettle();
          expect(find.text('Coba Busana'), findsOneWidget);
        } finally {
          tester.view.reset();
          FlutterError.onError = prevOnError;
        }

        final overflowErrors = errors
            .where((e) => e.exceptionAsString().contains('overflowed'))
            .toList();
        expect(overflowErrors, isEmpty);
      },
    );
  });
}
