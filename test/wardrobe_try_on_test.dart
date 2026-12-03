import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:jawara_app/core/config/app_config.dart';
import 'package:jawara_app/features/fashion/data/javanese_clothing_data.dart';
import 'package:jawara_app/features/fashion/screens/wardrobe_try_on_screen.dart';
import 'package:jawara_app/services/saved_garments_service.dart';
import 'package:jawara_app/services/virtual_try_on_service.dart';

// 1x1 PNG valid minimal untuk uji widget tanpa aset eksternal
final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SavedGarmentsService.instance.initialize();
    SavedGarmentsService.instance.savedItemIdsNotifier.value = {};
    SavedGarmentsService.instance.requestedEquipGarmentNotifier.value = null;
  });

  group('VirtualTryOnService Locked Contract & Security Tests', () {
    test('Request JSON matches locked 4-key Supabase contract and strips data URI prefix', () {
      const req = VirtualTryOnRequest(
        personImageBase64: 'data:image/jpeg;base64,ABC123==',
        garmentImageUrl:
            'https://raw.githubusercontent.com/fransisco-git/Project-Javara/hapus-3d/assets/koleksi/kebaya_kutubaru_beludru_solo.jpg',
        category: TryOnCategory.tops,
        garmentName: 'Kebaya Kutubaru Beludru Solo',
      );

      final payload = req.toJson();
      expect(
        payload.keys.toSet(),
        equals({
          'person_image_base64',
          'garment_image_url',
          'category',
          'garment_name',
        }),
      );
      expect(payload['person_image_base64'], equals('ABC123=='));
      expect(payload['category'], equals('tops'));
      expect(payload['garment_name'], equals('Kebaya Kutubaru Beludru Solo'));
    });

    test('Every Koleksi ClothingItem resolves to a valid public HTTPS garment URL', () {
      for (final item in JavaneseClothingData.clothingItems) {
        final url = AppConfig.resolvePublicGarmentUrl(item.imageAsset);
        final uri = Uri.tryParse(url);
        expect(uri, isNotNull);
        expect(uri!.scheme, equals('https'));
        expect(uri.host, isNotEmpty);
        expect(url, contains(item.imageAsset));
      }
    });

    test('generateTryOn calls ONLY Supabase virtual-try-on endpoint and parses data URI response', () async {
      late Uri capturedUri;
      late Map<String, String> capturedHeaders;
      late Map<String, dynamic> capturedBody;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedHeaders = request.headers;
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'result_image_url':
                'data:image/png;base64,${base64Encode(_kSamplePngBytes)}',
            'error': null,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = VirtualTryOnService(
        client: mockClient,
        endpointOverride: Uri.parse(
          'https://example-project.supabase.co/functions/v1/virtual-try-on',
        ),
        anonKeyOverride: 'public-anon-test-key',
      );

      final result = await service.generateTryOn(
        VirtualTryOnRequest(
          personImageBase64: base64Encode(_kSamplePngBytes),
          garmentImageUrl:
              'https://example-project.supabase.co/storage/v1/object/public/garments/kebaya.jpg',
          category: TryOnCategory.onePieces,
          garmentName: 'Dodot Kampuh Basahan',
        ),
      );

      expect(capturedUri.path, equals('/functions/v1/virtual-try-on'));
      expect(capturedUri.host, equals('example-project.supabase.co'));
      expect(capturedHeaders['apikey'], equals('public-anon-test-key'));
      expect(
        capturedHeaders['Authorization'],
        equals('Bearer public-anon-test-key'),
      );
      expect(capturedBody['category'], equals('one-pieces'));
      expect(result.success, isTrue);
      expect(result.isDataUri, isTrue);
      expect(result.decodeDataUriBytes(), isNotNull);
      expect(result.error, isNull);
    });

    test('generateTryOn handles server failure and malformed JSON gracefully without throwing', () async {
      final failClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'success': false,
            'result_image_url': null,
            'error': 'Pose foto kurang jelas.',
          }),
          422,
        );
      });

      final service = VirtualTryOnService(
        client: failClient,
        endpointOverride: Uri.parse(
          'https://example-project.supabase.co/functions/v1/virtual-try-on',
        ),
        anonKeyOverride: 'public-anon-test-key',
      );

      final result = await service.generateTryOn(
        VirtualTryOnRequest(
          personImageBase64: base64Encode(_kSamplePngBytes),
          garmentImageUrl: 'https://example.com/garment.jpg',
          category: TryOnCategory.auto,
          garmentName: 'Beskap Landhung Solo',
        ),
      );

      expect(result.success, isFalse);
      expect(result.error, equals('Pose foto kurang jelas.'));

      final malformedClient = MockClient((_) async => http.Response('not-json', 200));
      final malformedService = VirtualTryOnService(
        client: malformedClient,
        endpointOverride: Uri.parse(
          'https://example-project.supabase.co/functions/v1/virtual-try-on',
        ),
        anonKeyOverride: 'public-anon-test-key',
      );
      final malformedResult = await malformedService.generateTryOn(
        VirtualTryOnRequest(
          personImageBase64: base64Encode(_kSamplePngBytes),
          garmentImageUrl: 'https://example.com/garment.jpg',
          category: TryOnCategory.tops,
          garmentName: 'Beskap Landhung Solo',
        ),
      );
      expect(malformedResult.success, isFalse);
      expect(malformedResult.error, isNotEmpty);
    });

    test('generateTryOn returns clear message when Supabase is unconfigured', () async {
      final service = VirtualTryOnService(
        endpointOverride: Uri.parse(
          'https://example-project.supabase.co/functions/v1/virtual-try-on',
        ),
        anonKeyOverride: '',
      );

      final result = await service.generateTryOn(
        VirtualTryOnRequest(
          personImageBase64: base64Encode(_kSamplePngBytes),
          garmentImageUrl: 'https://example.com/garment.jpg',
          category: TryOnCategory.tops,
          garmentName: 'Beskap Landhung Solo',
        ),
      );

      expect(result.success, isFalse);
      expect(result.error, contains('Supabase'));
    });
  });

  group('WardrobeTryOnScreen UI, Flow & Overflow Tests', () {
    testWidgets(
      'Minimalist Wardrobe Try-On runs full success flow with Hasil/Asli toggle and zero AI clutter',
      (tester) async {
        tester.view.physicalSize = const Size(412 * 2, 915 * 2);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final mockClient = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': true,
              'result_image_url':
                  'data:image/png;base64,${base64Encode(_kSamplePngBytes)}',
              'error': null,
            }),
            200,
          );
        });
        final service = VirtualTryOnService(
          client: mockClient,
          endpointOverride: Uri.parse(
            'https://example-project.supabase.co/functions/v1/virtual-try-on',
          ),
          anonKeyOverride: 'public-anon-test-key',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: WardrobeTryOnScreen(
              tryOnService: service,
              initialPersonBytes: _kSamplePngBytes,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Wardrobe'), findsOneWidget);
        expect(find.textContaining('AI'), findsNothing);
        expect(find.text('Coba Busana'), findsOneWidget);

        await tester.tap(find.text('Coba Busana'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('try_on_result_memory_image')),
          findsOneWidget,
        );
        expect(find.text('Hasil'), findsOneWidget);
        expect(find.text('Asli'), findsOneWidget);

        // Toggle ke foto asli
        await tester.tap(find.text('Asli'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('person_preview_image')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'WardrobeTryOnScreen renders zero RenderFlex overflow across 320dp, 360dp, 412dp at 1.3 text scale',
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
                home: const WardrobeTryOnScreen(),
              ),
            );
            await tester.pumpAndSettle();
          }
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
