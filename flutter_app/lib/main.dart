import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/ads/ads_service.dart';
import 'core/storage/local_storage.dart';

/// نقطة دخول التطبيق: تهيئة التخزين المحلي وخدمة الإعلانات وبيانات التنسيق ثم التشغيل.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // تهيئة SharedPreferences (تعادل localStorage في تطبيق الويب).
  final prefs = await SharedPreferences.getInstance();

  // تهيئة بيانات تنسيق التواريخ العربية (ar-SA في تطبيق الويب).
  await initializeDateFormatting('ar');

  // تهيئة Unity Ads مرة واحدة فقط عند تشغيل التطبيق (دون تعطيل واجهة البداية).
  final adsService = UnityAdsService();
  unawaited(adsService.init());

  runApp(
    ProviderScope(
      overrides: [
        localStorageProvider.overrideWithValue(LocalStorage(prefs)),
        adsServiceProvider.overrideWithValue(adsService),
      ],
      child: const AdenCurrencyApp(),
    ),
  );
}
