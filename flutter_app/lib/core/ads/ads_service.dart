import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

import '../constants/app_constants.dart';

/// واجهة خدمة الإعلانات — تخفي تفاصيل Unity Ads عن بقية التطبيق.
abstract class AdsService {
  /// مُشعِر اكتمال التهيئة حتى لا يُبنى البانر قبل جاهزية Unity SDK.
  ValueListenable<bool> get initializedNotifier;

  /// هل تمت تهيئة Unity Ads بنجاح؟
  bool get isInitialized;

  /// هل الإعلان البيني محمّل وجاهز للعرض حالياً؟
  bool get isInterstitialReady;

  /// تهيئة Unity Ads مرة واحدة فقط عند تشغيل التطبيق.
  Future<void> init();

  /// تحميل مسبق للإعلان البيني.
  Future<void> loadInterstitial();

  /// عرض الإعلان البيني فقط إذا كان جاهزاً ومع احترام فترة التهدئة (Cooldown).
  Future<bool> showInterstitial({String trigger = 'interaction'});

  /// عرض إعلان بمكافأة (عند الطلب فقط لتجنب إهدار معدل العرض).
  Future<void> showRewarded();
}

/// تنفيذ آمن لا-يفعل-شيء للمنصات غير المدعومة (Web / Desktop).
class NoopAdsService implements AdsService {
  NoopAdsService();

  @override
  final ValueNotifier<bool> initializedNotifier = ValueNotifier<bool>(false);

  @override
  bool get isInitialized => false;

  @override
  bool get isInterstitialReady => false;

  @override
  Future<void> init() async =>
      debugPrint('[UnityAds][Init] Skipped (unsupported platform)');

  @override
  Future<void> loadInterstitial() async =>
      debugPrint('[UnityAds][Load] Skipped (unsupported platform)');

  @override
  Future<bool> showInterstitial({String trigger = 'interaction'}) async {
    debugPrint('[UnityAds][Show] Skipped ($trigger - unsupported platform)');
    return false;
  }

  @override
  Future<void> showRewarded() async =>
      debugPrint('[UnityAds][Rewarded] Skipped (unsupported platform)');
}

/// خدمة Unity Ads المركزية (Android / iOS).
///
/// تعالج:
/// 1. التهيئة مرة واحدة عند بدء التطبيق بـ testMode = kDebugMode.
/// 2. تتبّع جاهزية الإعلان البيني (`isInterstitialReady`) ومنع التحميل المزدوج.
/// 3. تطبيق Cooldown (دقيقتين أو 3 تفاعلات حقيقية) بعد العرض الأول.
/// 4. إعادة التحميل تلقائياً داخل `onComplete` و `onSkipped` و `onFailed`.
class UnityAdsService implements AdsService {
  @override
  final ValueNotifier<bool> initializedNotifier = ValueNotifier<bool>(false);

  bool _initialized = false;
  bool _isInitializing = false;
  int _initRetryCount = 0;
  static const int _maxInitRetries = 3;
  static const Duration _initRetryDelay = Duration(seconds: 15);
  Timer? _initRetryTimer;

  bool _isInterstitialReady = false;
  bool _isInterstitialLoading = false;
  bool _isShowingAd = false;

  DateTime? _lastInterstitialShownAt;
  int _interactionsSinceLastAd = 0;

  bool get _isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  bool get isInitialized => _initialized;

  @override
  bool get isInterstitialReady => _isInterstitialReady;

  @override
  Future<void> init() async {
    if (!_isSupported) {
      debugPrint('[UnityAds][Init] Platform not supported, skipping init.');
      return;
    }
    if (_initialized || _isInitializing) {
      debugPrint(
        '[UnityAds][Init] Already initialized=$_initialized, initializing=$_isInitializing',
      );
      return;
    }

    _isInitializing = true;
    debugPrint(
      '[UnityAds][Init] 🚀 Starting init (gameId: ${AppConstants.unityGameId}, '
      'testMode: ${AppConstants.unityTestMode})',
    );

    try {
      await UnityAds.init(
        gameId: AppConstants.unityGameId,
        testMode: AppConstants.unityTestMode,
        onComplete: () {
          _initialized = true;
          _isInitializing = false;
          _initRetryCount = 0;
          _initRetryTimer?.cancel();
          initializedNotifier.value = true;
          debugPrint('[UnityAds][Init] ✅ Complete!');

          // تحميل الإعلان البيني مسبقاً فور اكتمال التهيئة ليكون جاهزاً لأول تفاعل.
          unawaited(loadInterstitial());
        },
        onFailed: (error, message) {
          _initialized = false;
          _isInitializing = false;
          initializedNotifier.value = false;
          debugPrint('[UnityAds][Init][Failed] ❌ error=$error, message=$message');
          _scheduleInitRetry();
        },
      );
    } catch (e) {
      _isInitializing = false;
      debugPrint('[UnityAds][Init][Failed] ❌ Exception: $e');
      _scheduleInitRetry();
    }
  }

  /// جدولة إعادة محاولة التهيئة تلقائياً عند فشل الشبكة حتى تعود الإعلانات فور تحسّن الاتصال.
  void _scheduleInitRetry() {
    if (_initialized || _initRetryCount >= _maxInitRetries) {
      debugPrint(
        '[UnityAds][Init] 🛑 Stopped auto-retry (count=$_initRetryCount/$_maxInitRetries)',
      );
      return;
    }
    _initRetryTimer?.cancel();
    _initRetryCount++;
    debugPrint(
      '[UnityAds][Init] 🔄 Scheduling init retry $_initRetryCount/$_maxInitRetries '
      'in ${_initRetryDelay.inSeconds}s...',
    );
    _initRetryTimer = Timer(_initRetryDelay, () {
      if (!_initialized && !_isInitializing) {
        unawaited(init());
      }
    });
  }

  @override
  Future<void> loadInterstitial() async {
    const placementId = AppConstants.unityInterstitialPlacement;

    if (!_isSupported || !_initialized) {
      debugPrint('[UnityAds][Load] Skipped ($placementId): SDK not initialized.');
      return;
    }
    if (_isInterstitialReady) {
      debugPrint('[UnityAds][Load] Skipped ($placementId): Ad already ready.');
      return;
    }
    if (_isInterstitialLoading) {
      debugPrint('[UnityAds][Load] Skipped ($placementId): Load already in progress.');
      return;
    }

    _isInterstitialLoading = true;
    debugPrint('[UnityAds][Load] Requesting $placementId...');

    try {
      await UnityAds.load(
        placementId: placementId,
        onComplete: (id) {
          _isInterstitialLoading = false;
          _isInterstitialReady = true;
          debugPrint('[UnityAds][Load] Complete ($id) -> isAdReady = true');
        },
        onFailed: (id, error, message) {
          _isInterstitialLoading = false;
          _isInterstitialReady = false;
          debugPrint(
            '[UnityAds][Load][Failed] ($id) error=$error, message=$message',
          );
        },
      );
    } catch (e) {
      _isInterstitialLoading = false;
      _isInterstitialReady = false;
      debugPrint('[UnityAds][Load][Failed] ($placementId) Exception: $e');
    }
  }

  /// التحقق من شروط فترة التهدئة (Cooldown) وعدد التنقلات:
  /// - التفاعل الحقيقي الأول: يُسمح بالعرض فوراً لرفع معدل العرض (Show Rate).
  /// - بعد العرض الأول: يُسمح بالعرض عند مرور دقيقتين OR بعد 3 تفاعلات
  ///   (بشرط مرور 45 ثانية على الأقل لعدم إزعاج المستخدم).
  bool _canShowByCooldown() {
    if (_lastInterstitialShownAt == null) {
      return true;
    }
    final elapsed = DateTime.now().difference(_lastInterstitialShownAt!);
    final cooldownPassed = elapsed >= AppConstants.interstitialCooldown;
    final interactionsReached =
        _interactionsSinceLastAd >= AppConstants.interstitialInteractionInterval &&
        elapsed >= const Duration(seconds: 45);
    return cooldownPassed || interactionsReached;
  }

  @override
  Future<bool> showInterstitial({String trigger = 'interaction'}) async {
    const placementId = AppConstants.unityInterstitialPlacement;

    if (!_isSupported) return false;
    if (!_initialized) {
      debugPrint('[UnityAds][Show] Skipped ($trigger): SDK not initialized.');
      if (!_isInitializing) {
        unawaited(init());
      }
      return false;
    }
    if (_isShowingAd) {
      debugPrint('[UnityAds][Show] Skipped ($trigger): Another ad is showing.');
      return false;
    }

    _interactionsSinceLastAd++;

    if (!_canShowByCooldown()) {
      final elapsedSec = _lastInterstitialShownAt == null
          ? 0
          : DateTime.now().difference(_lastInterstitialShownAt!).inSeconds;
      debugPrint(
        '[UnityAds][Show] Cooldown active ($trigger) -> '
        'interactions=$_interactionsSinceLastAd/'
        '${AppConstants.interstitialInteractionInterval}, '
        'elapsed=${elapsedSec}s',
      );
      return false;
    }

    if (!_isInterstitialReady) {
      debugPrint(
        '[UnityAds][Show] Not ready ($trigger) -> isAdReady=false, loading now...',
      );
      unawaited(loadInterstitial());
      return false;
    }

    // استهلاك الإعلان الجاهز ومنع الاستدعاء المتكرر (لا نُفعّل Cooldown إلا عند العرض الفعلي).
    _isInterstitialReady = false;
    _isShowingAd = true;

    debugPrint('[UnityAds][Show] 🎬 Showing $placementId (trigger: $trigger)');

    try {
      await UnityAds.showVideoAd(
        placementId: placementId,
        onStart: (id) {
          debugPrint('[UnityAds][Show] ▶️ Started ($id)');
        },
        onClick: (id) {
          debugPrint('[UnityAds][Show] 👆 Clicked ($id)');
        },
        onComplete: (id) {
          _isShowingAd = false;
          _lastInterstitialShownAt = DateTime.now();
          _interactionsSinceLastAd = 0;
          debugPrint('[UnityAds][Show] ✅ Complete ($id) -> reloading next ad');
          unawaited(loadInterstitial());
        },
        onSkipped: (id) {
          _isShowingAd = false;
          _lastInterstitialShownAt = DateTime.now();
          _interactionsSinceLastAd = 0;
          debugPrint('[UnityAds][Show] ⏭️ Skipped ($id) -> reloading next ad');
          unawaited(loadInterstitial());
        },
        onFailed: (id, error, message) {
          _isShowingAd = false;
          debugPrint(
            '[UnityAds][Show][Failed] ❌ ($id) error=$error, message=$message -> reloading',
          );
          unawaited(loadInterstitial());
        },
      );
      return true;
    } catch (e) {
      _isShowingAd = false;
      debugPrint('[UnityAds][Show][Failed] ❌ ($placementId) Exception: $e');
      unawaited(loadInterstitial());
      return false;
    }
  }

  @override
  Future<void> showRewarded() async {
    const placementId = AppConstants.unityRewardedPlacement;
    if (!_isSupported || !_initialized || _isShowingAd) return;

    debugPrint('[UnityAds][Rewarded] Loading $placementId on demand...');
    final loadCompleter = Completer<bool>();
    try {
      await UnityAds.load(
        placementId: placementId,
        onComplete: (id) {
          debugPrint('[UnityAds][Rewarded][Load] Complete ($id)');
          if (!loadCompleter.isCompleted) loadCompleter.complete(true);
        },
        onFailed: (id, error, message) {
          debugPrint(
            '[UnityAds][Rewarded][Load][Failed] ($id) $error: $message',
          );
          if (!loadCompleter.isCompleted) loadCompleter.complete(false);
        },
      );

      final loaded = await loadCompleter.future
          .timeout(const Duration(seconds: 10), onTimeout: () => false);
      if (!loaded) return;

      _isShowingAd = true;
      await UnityAds.showVideoAd(
        placementId: placementId,
        onStart: (id) => debugPrint('[UnityAds][Rewarded][Show] Started ($id)'),
        onComplete: (id) {
          _isShowingAd = false;
          debugPrint('[UnityAds][Rewarded][Show] Complete ($id)');
        },
        onSkipped: (id) {
          _isShowingAd = false;
          debugPrint('[UnityAds][Rewarded][Show] Skipped ($id)');
        },
        onFailed: (id, error, message) {
          _isShowingAd = false;
          debugPrint(
            '[UnityAds][Rewarded][Show][Failed] ($id) $error: $message',
          );
        },
      );
    } catch (e) {
      _isShowingAd = false;
      debugPrint('[UnityAds][Rewarded][Failed] Exception: $e');
    }
  }
}

/// ودجت مستقل ومستقر لإعلان البانر (Banner_Android):
/// - ينتظر اكتمال `UnityAds.init()` قبل إنشاء `UnityBannerAd`.
/// - لا يُعاد إنشاؤه عند تحديث حالة الشاشة الرئيسية (مثل تبديل المدينة أو اللغة).
/// - يتعامل مع `onLoad` و `onFailed` ويخفي نفسه بأمان عند الفشل دون ترك فراغ.
class UnityBannerAdWidget extends ConsumerStatefulWidget {
  const UnityBannerAdWidget({super.key});

  @override
  ConsumerState<UnityBannerAdWidget> createState() =>
      _UnityBannerAdWidgetState();
}

class _UnityBannerAdWidgetState extends ConsumerState<UnityBannerAdWidget> {
  static const int _maxRetries = 3;
  static const Duration _retryDelay = Duration(seconds: 15);

  bool _isLoaded = false;
  bool _hasFailed = false;
  int _retryCount = 0;
  Timer? _retryTimer;

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _scheduleRetry() {
    if (_retryCount >= _maxRetries) {
      debugPrint(
        '[UnityAds][Banner] 🛑 Reached max retries ($_maxRetries), stopping.',
      );
      return;
    }
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryDelay, () {
      if (!mounted) return;
      debugPrint(
        '[UnityAds][Banner] 🔄 Retrying banner load '
        '(attempt ${_retryCount + 1}/$_maxRetries)...',
      );
      setState(() {
        _retryCount++;
        _hasFailed = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final adsService = ref.read(adsServiceProvider);

    return ValueListenableBuilder<bool>(
      valueListenable: adsService.initializedNotifier,
      builder: (context, isInitialized, _) {
        if (!isInitialized || _hasFailed) {
          return const SizedBox.shrink();
        }

        return SafeArea(
          top: false,
          bottom: false,
          child: Container(
            width: double.infinity,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(vertical: _isLoaded ? 4 : 0),
            child: SizedBox(
              width: BannerSize.standard.width.toDouble(),
              height: BannerSize.standard.height.toDouble(),
              child: UnityBannerAd(
                key: ValueKey('${AppConstants.unityBannerPlacement}_$_retryCount'),
                placementId: AppConstants.unityBannerPlacement,
                size: BannerSize.standard,
                onLoad: (placementId) {
                  debugPrint('[UnityAds][Banner] ✅ Loaded ($placementId)');
                  if (mounted && !_isLoaded) {
                    setState(() => _isLoaded = true);
                  }
                },
                onShown: (placementId) {
                  debugPrint(
                    '[UnityAds][Banner] 👁️ Shown / Impression ($placementId)',
                  );
                },
                onClick: (placementId) {
                  debugPrint('[UnityAds][Banner] 👆 Clicked ($placementId)');
                },
                onFailed: (placementId, error, message) {
                  debugPrint(
                    '[UnityAds][Banner][Failed] ❌ ($placementId) '
                    'error=$error, message=$message',
                  );
                  if (mounted) {
                    setState(() {
                      _isLoaded = false;
                      _hasFailed = true;
                    });
                    _scheduleRetry();
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// مزوّد خدمة الإعلانات المركزية (يتم تمرير النسخة المهيّأة من main.dart).
final adsServiceProvider = Provider<AdsService>((ref) => UnityAdsService());
