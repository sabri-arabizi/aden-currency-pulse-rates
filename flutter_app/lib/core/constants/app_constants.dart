/// ثوابت عامة للتطبيق: المدن، مفاتيح التخزين، ترتيب العملات، أنواع الذهب.
library;

import 'package:flutter/foundation.dart';

class AppConstants {
  AppConstants._();

  // المدن (تُخزَّن في قاعدة البيانات بالعربية)
  static const String cityAden = 'عدن';
  static const String citySanaa = 'صنعاء';

  // مفاتيح التخزين المحلي
  static const String languageKey = 'app-language';
  static const String goldLastUpdateKeyPrefix = 'gold_prices_last_update';

  // معرّفات Unity Ads (مطابقة للوحة تحكم Unity Ads)
  static const String unityGameId = '5967793';
  static const String unityBannerPlacement = 'Banner_Android';
  static const String unityInterstitialPlacement = 'Interstitial_Android';
  static const String unityRewardedPlacement = 'Rewarded_Android';

  /// وضع الاختبار في Unity Ads: true أثناء التطوير (Debug)، وfalse تلقائياً في الإنتاج (Release).
  static const bool unityTestMode = kDebugMode;

  /// الحد الزمني بين كل إعلان بيني وآخر (دقيقتان) لعدم إزعاج المستخدم.
  static const Duration interstitialCooldown = Duration(minutes: 2);

  /// عدد التفاعلات الحقيقية المطلوبة بين كل إعلان بيني وآخر بعد الإعلان الأول.
  static const int interstitialInteractionInterval = 3;

  /// أولوية ترتيب العملات: SAR ثم USD ثم AED ثم EGP ثم الباقي أبجدياً.
  static const Map<String, int> currencyPriority = {
    'SAR': 1,
    'USD': 2,
    'AED': 3,
    'EGP': 4,
  };

  /// أنواع الذهب المعتمدة للعرض.
  static const List<String> validGoldTypes = [
    'عيار 18',
    'عيار 21',
    'عيار 22',
    'جنيه ذهب',
  ];

  /// حد حداثة بيانات الذهب بالدقائق (30 دقيقة).
  static const int goldFreshnessThresholdMinutes = 30;

  /// فترة إعادة جلب أسعار الصرف تلقائياً.
  static const Duration ratesRefetchInterval = Duration(minutes: 2);
}
