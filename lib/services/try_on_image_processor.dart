import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// Hasil pemilihan atau pengambilan foto diri pengguna yang aman dari crash.
class PickedPhotoOutcome {
  const PickedPhotoOutcome._({
    this.bytes,
    this.cancelled = false,
    this.errorMessage,
  });

  const PickedPhotoOutcome.success(Uint8List data)
      : this._(bytes: data, cancelled: false, errorMessage: null);

  const PickedPhotoOutcome.cancelled()
      : this._(bytes: null, cancelled: true, errorMessage: null);

  const PickedPhotoOutcome.error(String message)
      : this._(bytes: null, cancelled: false, errorMessage: message);

  final Uint8List? bytes;
  final bool cancelled;
  final String? errorMessage;

  bool get hasPhoto => bytes != null && bytes!.isNotEmpty;
}

/// Pengelola pemilihan & kompresi foto diri untuk fitur Wardrobe Try-On.
///
/// Memanfaatkan kompresi native [ImagePicker] (`maxWidth: 1024`,
/// `maxHeight: 1024`, `imageQuality: 82`) agar bebas dependensi native tambahan
/// dan aman di APK release Android/iOS maupun Web.
class TryOnImageProcessor {
  TryOnImageProcessor({ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  static const double maxDimensionPx = 1024.0;
  static const int jpegQuality = 82;
  static const int maxAllowedBytes = 3 * 1024 * 1024; // 3 MB batas aman

  final ImagePicker _picker;

  Future<PickedPhotoOutcome> pickPersonPhoto(ImageSource source) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: maxDimensionPx,
        maxHeight: maxDimensionPx,
        imageQuality: jpegQuality,
        preferredCameraDevice: CameraDevice.front,
        requestFullMetadata: false,
      );

      if (file == null) {
        return const PickedPhotoOutcome.cancelled();
      }

      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        return const PickedPhotoOutcome.error(
          'File foto kosong atau rusak. Silakan pilih foto lain.',
        );
      }
      if (bytes.lengthInBytes > maxAllowedBytes) {
        return const PickedPhotoOutcome.error(
          'Ukuran foto terlalu besar. Gunakan foto beresolusi standar (maksimal 3 MB).',
        );
      }

      return PickedPhotoOutcome.success(bytes);
    } on PlatformException catch (e) {
      final code = e.code.toLowerCase();
      if (code.contains('camera') && code.contains('denied')) {
        return const PickedPhotoOutcome.error(
          'Izin kamera ditolak. Aktifkan izin kamera di pengaturan perangkat atau pilih foto dari galeri.',
        );
      }
      if (code.contains('photo') && code.contains('denied')) {
        return const PickedPhotoOutcome.error(
          'Izin galeri ditolak. Aktifkan izin foto di pengaturan perangkat Anda.',
        );
      }
      return const PickedPhotoOutcome.error(
        'Tidak dapat mengakses kamera atau galeri saat ini. Coba pilih sumber foto lainnya.',
      );
    } catch (_) {
      return const PickedPhotoOutcome.error(
        'Gagal memuat foto yang dipilih. Silakan coba lagi.',
      );
    }
  }

  /// Mengubah bytes foto terkompresi menjadi string base64 murni tanpa prefix data URI.
  static String encodeBase64(Uint8List bytes) => base64Encode(bytes);
}
