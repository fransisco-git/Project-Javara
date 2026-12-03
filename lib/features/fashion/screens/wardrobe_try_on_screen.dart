import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme.dart';
import '../../../services/saved_garments_service.dart';
import '../../../services/try_on_image_processor.dart';
import '../../../services/virtual_try_on_service.dart';
import '../../home/javara_bottom_nav.dart';
import '../ar/ar_pose_models.dart';
import '../data/javanese_clothing_data.dart';
import '../models/javanese_clothing_models.dart';
import '../widgets/garment_visual.dart';
import '../widgets/live_ar_camera_stage.dart';

/// Mode tampilan studio di tab Wardrobe.
enum WardrobeStudioMode {
  liveAr('Kamera Live'),
  photoStudio('Foto Studio');

  const WardrobeStudioMode(this.label);
  final String label;
}

/// Layar Wardrobe & Virtual Try-On JAVARA (Hybrid 2-Mode).
///
/// - **Kamera Live (100% Gratis, On-Device):** Cermin AR real-time melacak pose
///   tubuh & kepala menggunakan Google ML Kit untuk memadukan Blangkon/Kuluk,
///   Beskap/Kebaya/Surjan, Jarik Batik, dan Bros secara bersamaan tanpa biaya API.
/// - **Foto Studio:** Mengunggah foto atau mengambil potret bersih dari Kamera Live
///   untuk dirender secara realistis melalui Supabase Edge Function `virtual-try-on`.
class WardrobeTryOnScreen extends StatefulWidget {
  const WardrobeTryOnScreen({
    super.key,
    this.onOpenCatalog,
    this.tryOnService,
    this.imageProcessor,
    this.initialPersonBytes,
    this.initialMode,
    this.enableHardwareCamera = true,
    this.isActiveTab = true,
  });

  final VoidCallback? onOpenCatalog;
  final VirtualTryOnService? tryOnService;
  final TryOnImageProcessor? imageProcessor;
  final Uint8List? initialPersonBytes;
  final WardrobeStudioMode? initialMode;
  final bool enableHardwareCamera;
  final bool isActiveTab;

  @override
  State<WardrobeTryOnScreen> createState() => _WardrobeTryOnScreenState();
}

class _WardrobeTryOnScreenState extends State<WardrobeTryOnScreen> {
  // Palet galeri editorial hangat (kontras tinggi WCAG AA+)
  static const Color _bgCanvas = Color(0xFFFAF8F5);
  static const Color _surfaceCard = Color(0xFFFFFFFF);
  static const Color _surfaceMuted = Color(0xFFF2EDE4);
  static const Color _borderHairline = Color(0xFFE4DDD1);
  static const Color _inkPrimary = Color(0xFF181512);
  static const Color _inkSecondary = Color(0xFF63584D);
  static const Color _accentBronze = Color(0xFF9A7640);

  late final VirtualTryOnService _tryOnService;
  late final TryOnImageProcessor _imageProcessor;

  late WardrobeStudioMode _mode;
  Uint8List? _personPhotoBytes;
  late ClothingItem _selectedGarment;
  late TryOnCategory _selectedCategory;

  // Lapisan aktif multi-slot khusus untuk mode Kamera Live AR
  final Map<ArGarmentSlot, ClothingItem> _activeArLayers = {};
  String? _arHintMessage;

  // Cache hasil Foto Studio per (foto + busana + kategori) agar hemat kuota gratis
  final Map<String, VirtualTryOnResult> _resultCache = {};

  // Sumber daftar busana: 0 = Semua Katalog, 1 = Tersimpan
  int _railTabIndex = 0;
  ClothingCategory? _catalogFilter;

  bool _isProcessing = false;
  bool _showAfterResult = true;
  VirtualTryOnResult? _tryOnResult;
  Uint8List? _resultDataBytes;
  String? _errorMessage;

  // Token monoton untuk mengabaikan respons async usang saat pengguna reset/ganti foto
  int _requestToken = 0;

  @override
  void initState() {
    super.initState();
    _tryOnService = widget.tryOnService ?? VirtualTryOnService.instance;
    _imageProcessor = widget.imageProcessor ?? TryOnImageProcessor();
    _personPhotoBytes = widget.initialPersonBytes;

    // Jika sudah ada foto awal (mis. test / direct photo flow), buka di Foto Studio;
    // sebaliknya buka sesuai initialMode atau default Foto Studio jika tidak diminta Live AR.
    _mode = widget.initialMode ??
        (widget.initialPersonBytes != null
            ? WardrobeStudioMode.photoStudio
            : WardrobeStudioMode.photoStudio);

    SavedGarmentsService.instance.initialize();
    _selectedGarment = _resolveInitialGarment();
    _selectedCategory = TryOnCategory.fromClothingItem(_selectedGarment);
    _seedDefaultArLayers(_selectedGarment);

    SavedGarmentsService.instance.requestedEquipGarmentNotifier.addListener(
      _onExternalEquipRequested,
    );
  }

  ClothingItem _resolveInitialGarment() {
    final requested =
        SavedGarmentsService.instance.requestedEquipGarmentNotifier.value;
    if (requested != null) {
      return requested;
    }
    final saved = SavedGarmentsService.instance.getSavedClothingItems();
    if (saved.isNotEmpty) {
      return saved.first;
    }
    return JavaneseClothingData.upperBodyItems.first;
  }

  void _seedDefaultArLayers(ClothingItem primary) {
    final rig = ArGarmentRigConfig.forItem(primary);
    if (rig != null) {
      _activeArLayers[rig.slot] = primary;
    } else {
      final fallbackUpper = JavaneseClothingData.upperBodyItems.first;
      _activeArLayers[ArGarmentSlot.upperBody] = fallbackUpper;
    }
  }

  void _onExternalEquipRequested() {
    final requested =
        SavedGarmentsService.instance.requestedEquipGarmentNotifier.value;
    if (requested == null || !mounted) return;
    _selectGarment(requested);
    SavedGarmentsService.instance.requestedEquipGarmentNotifier.value = null;
  }

  @override
  void dispose() {
    SavedGarmentsService.instance.requestedEquipGarmentNotifier.removeListener(
      _onExternalEquipRequested,
    );
    super.dispose();
  }

  void _selectGarment(ClothingItem item) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedGarment = item;
      _selectedCategory = TryOnCategory.fromClothingItem(item);
      _errorMessage = null;

      final rig = ArGarmentRigConfig.forItem(item);
      if (rig != null) {
        _arHintMessage = null;
        if (_mode == WardrobeStudioMode.liveAr &&
            _activeArLayers[rig.slot]?.id == item.id &&
            _activeArLayers.length > 1) {
          _activeArLayers.remove(rig.slot);
        } else {
          _activeArLayers[rig.slot] = item;
        }
      } else if (_mode == WardrobeStudioMode.liveAr) {
        _arHintMessage =
            '${item.name} lebih optimal dicoba pada mode Foto Studio.';
      }
    });
  }

  void _removeArSlot(ArGarmentSlot slot) {
    setState(() {
      _activeArLayers.remove(slot);
    });
  }

  void _switchMode(WardrobeStudioMode nextMode) {
    if (_mode == nextMode || _isProcessing) return;
    HapticFeedback.selectionClick();
    setState(() {
      _mode = nextMode;
      _errorMessage = null;
      if (nextMode == WardrobeStudioMode.liveAr && _activeArLayers.isEmpty) {
        _seedDefaultArLayers(_selectedGarment);
      }
      if (nextMode == WardrobeStudioMode.photoStudio) {
        _arHintMessage = null;
      }
    });
  }

  void _resetStage() {
    HapticFeedback.lightImpact();
    _requestToken++;
    setState(() {
      if (_mode == WardrobeStudioMode.liveAr) {
        _activeArLayers.clear();
        _arHintMessage = null;
      } else {
        _personPhotoBytes = null;
        _tryOnResult = null;
        _resultDataBytes = null;
        _isProcessing = false;
        _showAfterResult = true;
        _errorMessage = null;
      }
    });
  }

  Future<void> _onCapturedFromLiveCamera(Uint8List cleanPhotoBytes) async {
    if (!mounted) return;
    _requestToken++;
    setState(() {
      _personPhotoBytes = cleanPhotoBytes;
      _tryOnResult = null;
      _resultDataBytes = null;
      _showAfterResult = true;
      _errorMessage = null;
      _arHintMessage = null;
      _mode = WardrobeStudioMode.photoStudio;
    });
    await _runTryOn();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    if (_isProcessing) return;
    HapticFeedback.selectionClick();
    final outcome = await _imageProcessor.pickPersonPhoto(source);
    if (!mounted) return;

    if (outcome.cancelled) return;
    if (!outcome.hasPhoto) {
      setState(() {
        _errorMessage = outcome.errorMessage ??
            'Foto belum berhasil dimuat. Silakan coba lagi.';
      });
      return;
    }

    _requestToken++;
    setState(() {
      _personPhotoBytes = outcome.bytes;
      _tryOnResult = null;
      _resultDataBytes = null;
      _showAfterResult = true;
      _errorMessage = null;
    });
  }

  Future<void> _showPhotoSourceSheet() async {
    if (_isProcessing) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: _borderHairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Pilih Sumber Foto',
                  style: JText.serif(
                    16,
                    weight: FontWeight.w700,
                    color: _inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Gunakan foto setengah atau seluruh badan menghadap depan dengan pencahayaan merata.',
                  style: JText.sans(12, color: _inkSecondary, height: 1.4),
                ),
                const SizedBox(height: 16),
                _SourceSheetTile(
                  icon: Icons.photo_library_outlined,
                  title: 'Pilih dari Galeri',
                  subtitle: 'Otomatis dikompresi maksimal 1024 px',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _pickPhoto(ImageSource.gallery);
                  },
                ),
                const SizedBox(height: 10),
                _SourceSheetTile(
                  icon: Icons.photo_camera_outlined,
                  title: 'Ambil dengan Kamera',
                  subtitle: 'Gunakan kamera depan atau belakang',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _pickPhoto(ImageSource.camera);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _cacheKeyFor(Uint8List bytes, ClothingItem item, TryOnCategory cat) {
    final head = bytes.isNotEmpty ? bytes.first : 0;
    final mid = bytes.length > 1 ? bytes[bytes.length ~/ 2] : 0;
    final tail = bytes.isNotEmpty ? bytes.last : 0;
    return '${bytes.length}_${head}_${mid}_${tail}_${item.id}_${cat.apiValue}';
  }

  Future<void> _runTryOn() async {
    final personBytes = _personPhotoBytes;
    if (personBytes == null || personBytes.isEmpty) {
      setState(() {
        _errorMessage = 'Pilih foto diri terlebih dahulu untuk mencoba busana.';
      });
      return;
    }
    if (_isProcessing) return;

    // Cek cache lokal agar pasangan foto+busana identik tidak menghabiskan kuota gratis
    final cacheKey = _cacheKeyFor(
      personBytes,
      _selectedGarment,
      _selectedCategory,
    );
    final cached = _resultCache[cacheKey];
    if (cached != null && cached.success && cached.resultImageUrl != null) {
      HapticFeedback.selectionClick();
      setState(() {
        _tryOnResult = cached;
        _resultDataBytes =
            cached.isDataUri ? cached.decodeDataUriBytes() : null;
        _showAfterResult = true;
        _errorMessage = null;
      });
      return;
    }

    HapticFeedback.mediumImpact();
    final currentToken = ++_requestToken;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    final request = VirtualTryOnRequest(
      personImageBase64: TryOnImageProcessor.encodeBase64(personBytes),
      garmentImageUrl: AppConfig.resolvePublicGarmentUrl(
        _selectedGarment.imageAsset,
      ),
      category: _selectedCategory,
      garmentName: _selectedGarment.name,
    );

    final result = await _tryOnService.generateTryOn(request);
    if (!mounted || currentToken != _requestToken) return;

    if (result.success && result.resultImageUrl != null) {
      final decodedBytes = result.isDataUri ? result.decodeDataUriBytes() : null;
      if (result.isDataUri && decodedBytes == null) {
        setState(() {
          _isProcessing = false;
          _errorMessage = 'Gambar hasil tidak dapat didekode. Silakan coba lagi.';
        });
        return;
      }

      _resultCache[cacheKey] = result;
      setState(() {
        _isProcessing = false;
        _tryOnResult = result;
        _resultDataBytes = decodedBytes;
        _showAfterResult = true;
        _errorMessage = null;
      });
    } else {
      setState(() {
        _isProcessing = false;
        _errorMessage =
            result.error ?? 'Gagal memproses coba busana. Silakan coba lagi.';
      });
    }
  }

  List<ClothingItem> _filteredCatalogItems(List<ClothingItem> savedItems) {
    if (_railTabIndex == 1) {
      return savedItems;
    }
    if (_catalogFilter == null) {
      return JavaneseClothingData.clothingItems;
    }
    return JavaneseClothingData.clothingItems
        .where((item) => item.category == _catalogFilter)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = JavaraBottomNav.contentBottomPadding(context, extra: 24);
    final isLiveAr = _mode == WardrobeStudioMode.liveAr;

    return Scaffold(
      backgroundColor: _bgCanvas,
      body: SafeArea(
        bottom: false,
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(420),
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, 12, 20, bottomPad),
          children: [
            _buildEditorialHeader(),
            const SizedBox(height: 12),
            _buildModeSwitcher(),
            const SizedBox(height: 14),
            RepaintBoundary(
              child: isLiveAr
                  ? LiveArCameraStage(
                      activeLayers: _activeArLayers,
                      onRemoveSlot: _removeArSlot,
                      onCaptureCleanPhoto: _onCapturedFromLiveCamera,
                      enableHardwareCamera:
                          widget.enableHardwareCamera && widget.isActiveTab,
                      isCapturingForStudio: _isProcessing,
                    )
                  : _buildPortraitStage(),
            ),
            if (isLiveAr && _arHintMessage != null) ...[
              const SizedBox(height: 12),
              _buildArHintBanner(_arHintMessage!),
            ],
            if (!isLiveAr && _errorMessage != null) ...[
              const SizedBox(height: 12),
              _buildErrorBanner(_errorMessage!),
            ],
            const SizedBox(height: 16),
            _buildSelectedGarmentBar(isLiveAr: isLiveAr),
            if (!isLiveAr) ...[
              const SizedBox(height: 14),
              _buildPrimaryActionRow(),
            ],
            const SizedBox(height: 22),
            _buildGarmentRailSection(isLiveAr: isLiveAr),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorialHeader() {
    final hasActiveVisual = _mode == WardrobeStudioMode.liveAr
        ? _activeArLayers.isNotEmpty
        : (_personPhotoBytes != null || _tryOnResult != null);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Wardrobe',
                style: JText.editorial(
                  24,
                  weight: FontWeight.w700,
                  color: _inkPrimary,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Ruang Coba Busana Adat Jawa Tengah',
                style: JText.sans(
                  12,
                  weight: FontWeight.w400,
                  color: _inkSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (hasActiveVisual)
          TextButton(
            onPressed: _resetStage,
            style: TextButton.styleFrom(
              foregroundColor: _inkSecondary,
              minimumSize: const Size(48, 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(
              'Atur Ulang',
              style: JText.sans(
                12.5,
                weight: FontWeight.w600,
                color: _inkSecondary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildModeSwitcher() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderHairline, width: 0.9),
      ),
      child: Row(
        children: [
          for (final m in WardrobeStudioMode.values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _switchMode(m),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: _mode == m ? _inkPrimary : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        m == WardrobeStudioMode.liveAr
                            ? Icons.videocam_outlined
                            : Icons.photo_outlined,
                        size: 16,
                        color: _mode == m ? _bgCanvas : _inkSecondary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            m.label,
                            style: JText.sans(
                              12.5,
                              weight:
                                  _mode == m ? FontWeight.w700 : FontWeight.w500,
                              color: _mode == m ? _bgCanvas : _inkSecondary,
                            ),
                            maxLines: 1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildArHintBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderHairline, width: 1.0),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 17,
            color: _accentBronze,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: JText.sans(11.5, color: _inkSecondary, height: 1.35),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => _switchMode(WardrobeStudioMode.photoStudio),
            style: TextButton.styleFrom(
              foregroundColor: _inkPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Foto Studio',
              style: JText.sans(11.5, weight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortraitStage() {
    final hasResult = _tryOnResult != null && _tryOnResult!.success;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxStageHeight = (screenHeight * 0.48).clamp(280.0, 460.0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxStageHeight),
      child: AspectRatio(
        aspectRatio: 3 / 4,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: _surfaceMuted,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderHairline, width: 1.0),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Konten visual utama
              if (_personPhotoBytes == null)
                _buildEmptyStageContent()
              else if (hasResult && _showAfterResult)
                _buildTryOnResultImage(_tryOnResult!)
              else
                Image.memory(
                  _personPhotoBytes!,
                  key: const ValueKey('person_preview_image'),
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => _buildEmptyStageContent(),
                ),

              // Kontrol minimal di sudut atas saat foto tersedia
              if (_personPhotoBytes != null && !_isProcessing) ...[
                if (hasResult)
                  Positioned(
                    top: 12,
                    left: 12,
                    child: _buildBeforeAfterPill(),
                  ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Material(
                    color: const Color(0xE6FAF8F5),
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: _showPhotoSourceSheet,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _borderHairline,
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.photo_camera_outlined,
                              size: 14,
                              color: _inkPrimary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Ganti Foto',
                              style: JText.sans(
                                11.5,
                                weight: FontWeight.w600,
                                color: _inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],

              // Overlay pemrosesan editorial tenang
              if (_isProcessing)
                ColoredBox(
                  color: const Color(0xCC181512),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.0,
                              color: Color(0xFFFAF8F5),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Menyesuaikan busana',
                            style: JText.serif(
                              15,
                              weight: FontWeight.w600,
                              color: const Color(0xFFFAF8F5),
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _selectedGarment.name,
                            style: JText.sans(
                              12,
                              color: const Color(0xFFD6CEC2),
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyStageContent() {
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: _surfaceCard,
                shape: BoxShape.circle,
                border: Border.all(color: _borderHairline, width: 1.0),
              ),
              child: const Icon(
                Icons.checkroom_outlined,
                size: 24,
                color: _inkPrimary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Unggah Foto Diri',
              style: JText.serif(
                15.5,
                weight: FontWeight.w700,
                color: _inkPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              'Gunakan foto tampak depan dengan pencahayaan merata untuk mencoba busana adat pilihan.',
              style: JText.sans(
                12,
                color: _inkSecondary,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 17),
                  label: const Text('Galeri'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _inkPrimary,
                    backgroundColor: _surfaceCard,
                    side: const BorderSide(color: _borderHairline, width: 1.0),
                    minimumSize: const Size(108, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 17),
                  label: const Text('Kamera'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _inkPrimary,
                    backgroundColor: _surfaceCard,
                    side: const BorderSide(color: _borderHairline, width: 1.0),
                    minimumSize: const Size(108, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTryOnResultImage(VirtualTryOnResult result) {
    if (_resultDataBytes != null) {
      return Image.memory(
        _resultDataBytes!,
        key: const ValueKey('try_on_result_memory_image'),
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildResultImageFallback(),
      );
    }

    return Image.network(
      result.resultImageUrl!,
      key: ValueKey('try_on_result_network_${result.resultImageUrl}'),
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      gaplessPlayback: true,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const ColoredBox(
          color: _surfaceMuted,
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.0,
                color: _inkPrimary,
              ),
            ),
          ),
        );
      },
      errorBuilder: (_, _, _) => _buildResultImageFallback(),
    );
  }

  Widget _buildResultImageFallback() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(
          'Gambar hasil tidak dapat ditampilkan. Ketuk Coba Busana untuk memuat ulang.',
          style: JText.sans(12, color: _inkSecondary),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildBeforeAfterPill() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xE6FAF8F5),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderHairline, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSegmentChip(
            label: 'Hasil',
            selected: _showAfterResult,
            onTap: () => setState(() => _showAfterResult = true),
          ),
          _buildSegmentChip(
            label: 'Asli',
            selected: !_showAfterResult,
            onTap: () => setState(() => _showAfterResult = false),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? _inkPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: JText.sans(
            11,
            weight: FontWeight.w600,
            color: selected ? _bgCanvas : _inkSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFDF3F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE3C2B8), width: 1.0),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: Color(0xFF8C3B2B),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: JText.sans(
                12,
                color: const Color(0xFF5D261B),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedGarmentBar({required bool isLiveAr}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderHairline, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 54,
                  height: 68,
                  child: GarmentPhotoVisual(
                    item: _selectedGarment,
                    alignment: Alignment.topCenter,
                    fallbackFontSize: 12,
                    fallbackPadding: const EdgeInsets.all(4),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isLiveAr ? 'PADUAN BUSANA AKTIF' : 'BUSANA TERPILIH',
                      style: JText.sans(
                        10,
                        weight: FontWeight.w700,
                        color: _accentBronze,
                        letterSpacing: 0.9,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _selectedGarment.name,
                      style: JText.serif(
                        14.5,
                        weight: FontWeight.w700,
                        color: _inkPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isLiveAr
                          ? 'Ketuk item di bawah untuk memadukan Atasan, Jarik, Kepala & Bros'
                          : '${_selectedGarment.region.title} · ${_selectedGarment.category.label}',
                      style: JText.sans(
                        11.5,
                        color: _inkSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              ValueListenableBuilder<Set<String>>(
                valueListenable:
                    SavedGarmentsService.instance.savedItemIdsNotifier,
                builder: (context, savedIds, _) {
                  final isSaved = savedIds.contains(_selectedGarment.id);
                  return IconButton(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      SavedGarmentsService.instance.toggleSave(
                        _selectedGarment.id,
                      );
                    },
                    tooltip: isSaved
                        ? 'Hapus dari Tersimpan'
                        : 'Simpan ke Tersimpan',
                    icon: Icon(
                      isSaved
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_outline_rounded,
                      color: isSaved ? _accentBronze : _inkSecondary,
                      size: 21,
                    ),
                  );
                },
              ),
            ],
          ),
          if (!isLiveAr) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: _borderHairline),
            const SizedBox(height: 10),
            // Pemilih kategori API yang tenang (auto | tops | bottoms | one-pieces)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  Text(
                    'Jenis:',
                    style: JText.sans(
                      11.5,
                      weight: FontWeight.w600,
                      color: _inkSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  for (final category in TryOnCategory.values) ...[
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        selected: _selectedCategory == category,
                        showCheckmark: false,
                        label: Text(category.label),
                        labelStyle: JText.sans(
                          11.5,
                          weight: _selectedCategory == category
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: _selectedCategory == category
                              ? _bgCanvas
                              : _inkPrimary,
                        ),
                        selectedColor: _inkPrimary,
                        backgroundColor: _surfaceMuted,
                        side: BorderSide(
                          color: _selectedCategory == category
                              ? _inkPrimary
                              : _borderHairline,
                          width: 0.8,
                        ),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        onSelected: _isProcessing
                            ? null
                            : (_) {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedCategory = category);
                              },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPrimaryActionRow() {
    final canRun = _personPhotoBytes != null && !_isProcessing;
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: canRun ? _runTryOn : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: _inkPrimary,
          disabledBackgroundColor: const Color(0xFFD6CFC4),
          foregroundColor: _bgCanvas,
          disabledForegroundColor: const Color(0xFF7D7469),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          _isProcessing
              ? 'Memproses...'
              : _tryOnResult != null
                  ? 'Coba Ulang Busana'
                  : 'Coba Busana',
          style: JText.sans(
            14,
            weight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  Widget _buildGarmentRailSection({required bool isLiveAr}) {
    return ValueListenableBuilder<Set<String>>(
      valueListenable: SavedGarmentsService.instance.savedItemIdsNotifier,
      builder: (context, savedIds, _) {
        final savedItems =
            SavedGarmentsService.instance.getSavedClothingItems();
        final displayedItems = _filteredCatalogItems(savedItems);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Underline tab switcher minimalis
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  _buildUnderlineTab(
                    label: 'Katalog Busana',
                    selected: _railTabIndex == 0,
                    onTap: () => setState(() => _railTabIndex = 0),
                  ),
                  const SizedBox(width: 20),
                  _buildUnderlineTab(
                    label: 'Tersimpan (${savedItems.length})',
                    selected: _railTabIndex == 1,
                    onTap: () => setState(() => _railTabIndex = 1),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (_railTabIndex == 0) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    _buildFilterChip('Semua', null),
                    _buildFilterChip('Atasan', ClothingCategory.upperBody),
                    _buildFilterChip('Bawahan', ClothingCategory.lowerBody),
                    _buildFilterChip('Kepala', ClothingCategory.headwear),
                    _buildFilterChip('Aksesoris', ClothingCategory.accessories),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            if (displayedItems.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _surfaceCard,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _borderHairline, width: 1.0),
                ),
                child: Column(
                  children: [
                    Text(
                      'Belum ada busana tersimpan',
                      style: JText.serif(
                        14,
                        weight: FontWeight.w700,
                        color: _inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Simpan busana favorit dari tab Koleksi agar cepat dipilih di sini.',
                      style: JText.sans(12, color: _inkSecondary),
                      textAlign: TextAlign.center,
                    ),
                    if (widget.onOpenCatalog != null) ...[
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: widget.onOpenCatalog,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _inkPrimary,
                          side: const BorderSide(color: _borderHairline),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text('Lihat Koleksi'),
                      ),
                    ],
                  ],
                ),
              )
            else
              SizedBox(
                height: 184,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(360),
                  physics: const BouncingScrollPhysics(),
                  itemCount: displayedItems.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final item = displayedItems[index];
                    final isEquippedInAr = _activeArLayers.values.any(
                      (layerItem) => layerItem.id == item.id,
                    );
                    final isSelected = isLiveAr
                        ? isEquippedInAr
                        : (item.id == _selectedGarment.id);
                    return RepaintBoundary(
                      child: _GarmentGalleryTile(
                        item: item,
                        isSelected: isSelected,
                        showLiveReadyBadge:
                            isLiveAr && ArGarmentRigConfig.isSupported(item),
                        onTap: () => _selectGarment(item),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildUnderlineTab({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? _inkPrimary : Colors.transparent,
              width: 1.8,
            ),
          ),
        ),
        child: Text(
          label,
          style: JText.sans(
            13,
            weight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? _inkPrimary : _inkSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, ClothingCategory? category) {
    final isSelected = _catalogFilter == category;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        selected: isSelected,
        showCheckmark: false,
        label: Text(label),
        labelStyle: JText.sans(
          11.5,
          weight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? _bgCanvas : _inkPrimary,
        ),
        selectedColor: _inkPrimary,
        backgroundColor: _surfaceCard,
        side: BorderSide(
          color: isSelected ? _inkPrimary : _borderHairline,
          width: 0.9,
        ),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        onSelected: (_) {
          HapticFeedback.selectionClick();
          setState(() => _catalogFilter = category);
        },
      ),
    );
  }
}

class _GarmentGalleryTile extends StatelessWidget {
  const _GarmentGalleryTile({
    required this.item,
    required this.isSelected,
    required this.onTap,
    this.showLiveReadyBadge = false,
  });

  final ClothingItem item;
  final bool isSelected;
  final VoidCallback onTap;
  final bool showLiveReadyBadge;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 110,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF181512)
                        : const Color(0xFFE4DDD1),
                    width: isSelected ? 1.8 : 1.0,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GarmentPhotoVisual(
                      item: item,
                      alignment: Alignment.topCenter,
                      fallbackFontSize: 16,
                      fallbackPadding: const EdgeInsets.all(6),
                    ),
                    if (isSelected)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: const BoxDecoration(
                            color: Color(0xFF181512),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 13,
                            color: Color(0xFFFAF8F5),
                          ),
                        ),
                      )
                    else if (showLiveReadyBadge)
                      Positioned(
                        bottom: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xB8181512),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Live',
                            style: JText.sans(
                              9,
                              weight: FontWeight.w600,
                              color: const Color(0xFFFAF8F5),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.name,
              style: JText.serif(
                11.5,
                weight: isSelected ? FontWeight.w700 : FontWeight.w600,
                color: const Color(0xFF181512),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              item.region.title,
              style: JText.sans(
                10,
                color: const Color(0xFF63584D),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceSheetTile extends StatelessWidget {
  const _SourceSheetTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFAF8F5),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE4DDD1), width: 1.0),
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: const Color(0xFF181512)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: JText.sans(
                        13.5,
                        weight: FontWeight.w600,
                        color: const Color(0xFF181512),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: JText.sans(
                        11.5,
                        color: const Color(0xFF63584D),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: Color(0xFF63584D),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
