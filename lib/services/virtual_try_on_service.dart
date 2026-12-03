import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../features/fashion/models/javanese_clothing_models.dart';

/// Kategori busana yang dikunci pada kontrak API `virtual-try-on`.
enum TryOnCategory {
  auto('auto', 'Otomatis'),
  tops('tops', 'Atasan'),
  bottoms('bottoms', 'Bawahan'),
  onePieces('one-pieces', 'Setelan');

  const TryOnCategory(this.apiValue, this.label);

  final String apiValue;
  final String label;

  /// Menentukan kategori try-on bawaan dari [ClothingItem].
  static TryOnCategory fromClothingItem(ClothingItem item) {
    final lowerId = item.id.toLowerCase();
    if (lowerId.contains('dodot') ||
        lowerId.contains('kampuh') ||
        lowerId.contains('basahan')) {
      return TryOnCategory.onePieces;
    }
    switch (item.category) {
      case ClothingCategory.upperBody:
        return TryOnCategory.tops;
      case ClothingCategory.lowerBody:
        return TryOnCategory.bottoms;
      case ClothingCategory.headwear:
      case ClothingCategory.accessories:
        return TryOnCategory.auto;
    }
  }
}

/// Kontrak request terkunci dari Flutter ke Supabase Edge Function `virtual-try-on`.
class VirtualTryOnRequest {
  const VirtualTryOnRequest({
    required this.personImageBase64,
    required this.garmentImageUrl,
    required this.category,
    required this.garmentName,
  });

  final String personImageBase64;
  final String garmentImageUrl;
  final TryOnCategory category;
  final String garmentName;

  Map<String, dynamic> toJson() => {
        'person_image_base64': _stripDataUriPrefix(personImageBase64),
        'garment_image_url': garmentImageUrl.trim(),
        'category': category.apiValue,
        'garment_name': garmentName.trim(),
      };

  static String _stripDataUriPrefix(String raw) {
    final trimmed = raw.trim();
    final commaIndex = trimmed.indexOf(',');
    if (trimmed.startsWith('data:') && commaIndex != -1) {
      return trimmed.substring(commaIndex + 1).trim();
    }
    return trimmed;
  }
}

/// Kontrak response terkunci dari Supabase Edge Function `virtual-try-on`.
class VirtualTryOnResult {
  const VirtualTryOnResult({
    required this.success,
    this.resultImageUrl,
    this.error,
  });

  factory VirtualTryOnResult.failure(String message) => VirtualTryOnResult(
        success: false,
        resultImageUrl: null,
        error: message,
      );

  factory VirtualTryOnResult.fromJson(Map<String, dynamic> json) {
    final rawSuccess = json['success'] == true;
    final rawUrl = json['result_image_url']?.toString().trim();
    final rawError = json['error']?.toString().trim();

    if (rawSuccess && rawUrl != null && rawUrl.isNotEmpty) {
      return VirtualTryOnResult(
        success: true,
        resultImageUrl: rawUrl,
        error: null,
      );
    }

    return VirtualTryOnResult(
      success: false,
      resultImageUrl: null,
      error: (rawError != null && rawError.isNotEmpty)
          ? rawError
          : 'Hasil visual belum tersedia. Silakan coba lagi.',
    );
  }

  final bool success;
  final String? resultImageUrl;
  final String? error;

  bool get isDataUri =>
      resultImageUrl != null && resultImageUrl!.startsWith('data:image/');

  /// Mendekode aman `data:image/...;base64,...` menjadi bytes tanpa throw.
  Uint8List? decodeDataUriBytes() {
    final value = resultImageUrl;
    if (value == null || !value.startsWith('data:image/')) return null;
    final commaIndex = value.indexOf(',');
    if (commaIndex == -1 || commaIndex >= value.length - 1) return null;
    try {
      final decoded = base64Decode(value.substring(commaIndex + 1).trim());
      return decoded.isEmpty ? null : decoded;
    } catch (_) {
      return null;
    }
  }
}

/// Layanan klien Flutter untuk Supabase Edge Function `virtual-try-on`.
///
/// Aturan keamanan terkunci:
/// - Flutter HANYA memanggil satu endpoint: `${SUPABASE_URL}/functions/v1/virtual-try-on`.
/// - Seluruh kredensial provider try-on disimpan secara eksklusif di Supabase Secrets.
class VirtualTryOnService {
  VirtualTryOnService({
    this.client,
    this.endpointOverride,
    this.anonKeyOverride,
    this.timeout = const Duration(seconds: 60),
  });

  static final VirtualTryOnService instance = VirtualTryOnService();

  final http.Client? client;
  final Uri? endpointOverride;
  final String? anonKeyOverride;
  final Duration timeout;

  bool get isConfigured {
    final key = (anonKeyOverride ?? AppConfig.supabaseAnonKey).trim();
    final endpoint = endpointOverride ?? AppConfig.virtualTryOnEndpoint;
    return key.isNotEmpty &&
        endpoint.hasScheme &&
        (endpoint.scheme == 'https' || endpoint.scheme == 'http') &&
        endpoint.host.isNotEmpty;
  }

  Future<VirtualTryOnResult> generateTryOn(VirtualTryOnRequest request) async {
    final cleanBase64 =
        request.toJson()['person_image_base64'] as String? ?? '';
    if (cleanBase64.isEmpty) {
      return VirtualTryOnResult.failure(
        'Pilih foto diri terlebih dahulu sebelum mencoba busana.',
      );
    }

    final garmentUrl = request.garmentImageUrl.trim();
    final parsedGarmentUri = Uri.tryParse(garmentUrl);
    if (parsedGarmentUri == null ||
        !(parsedGarmentUri.isScheme('https') ||
            parsedGarmentUri.isScheme('http')) ||
        parsedGarmentUri.host.isEmpty) {
      return VirtualTryOnResult.failure(
        'URL gambar busana tidak valid. Coba pilih busana lainnya.',
      );
    }

    if (!isConfigured) {
      return VirtualTryOnResult.failure(
        'Layanan Wardrobe Try-On belum terhubung ke Supabase. Pastikan SUPABASE_URL dan SUPABASE_ANON_KEY telah dikonfigurasi saat build.',
      );
    }

    final endpoint = endpointOverride ?? AppConfig.virtualTryOnEndpoint;
    final anonKey = (anonKeyOverride ?? AppConfig.supabaseAnonKey).trim();
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;

    try {
      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'apikey': anonKey,
      };
      if (!anonKey.startsWith('sb_publishable_')) {
        headers['Authorization'] = 'Bearer $anonKey';
      }

      final response = await httpClient
          .post(
            endpoint,
            headers: headers,
            body: jsonEncode(request.toJson()),
          )
          .timeout(timeout);

      final Map<String, dynamic>? decoded = _safeDecodeJsonMap(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (decoded == null) {
          return VirtualTryOnResult.failure(
            'Respons server tidak dapat dibaca. Silakan coba lagi.',
          );
        }
        final result = VirtualTryOnResult.fromJson(decoded);
        if (result.success && result.isDataUri) {
          if (result.decodeDataUriBytes() == null) {
            return VirtualTryOnResult.failure(
              'Format gambar hasil tidak valid. Silakan coba lagi.',
            );
          }
        }
        return result;
      }

      final serverError = decoded?['error']?.toString().trim();
      if (serverError != null && serverError.isNotEmpty) {
        return VirtualTryOnResult.failure(serverError);
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        return VirtualTryOnResult.failure(
          'Akses ke layanan Try-On ditolak. Periksa konfigurasi Supabase Anon Key.',
        );
      }
      if (response.statusCode == 429) {
        return VirtualTryOnResult.failure(
          'Permintaan sedang padat. Tunggu beberapa saat lalu coba lagi.',
        );
      }
      if (response.statusCode >= 500) {
        return VirtualTryOnResult.failure(
          'Server Try-On sedang sibuk. Silakan coba beberapa saat lagi.',
        );
      }

      return VirtualTryOnResult.failure(
        'Gagal memproses coba busana (kode ${response.statusCode}).',
      );
    } on TimeoutException {
      return VirtualTryOnResult.failure(
        'Waktu pemrosesan habis. Pastikan koneksi internet stabil lalu coba lagi.',
      );
    } on http.ClientException catch (e) {
      debugPrint('VirtualTryOnService network error: $e');
      return VirtualTryOnResult.failure(
        'Tidak dapat terhubung ke server. Periksa koneksi internet Anda.',
      );
    } catch (e) {
      debugPrint('VirtualTryOnService unexpected error: $e');
      return VirtualTryOnResult.failure(
        'Terjadi kendala saat memproses foto. Silakan coba lagi.',
      );
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  Map<String, dynamic>? _safeDecodeJsonMap(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map<String, dynamic>) return parsed;
      return null;
    } catch (_) {
      return null;
    }
  }
}
