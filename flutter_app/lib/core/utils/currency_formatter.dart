import 'package:intl/intl.dart';

// قواعد تنسيق أرقام العملات بدون أي أصفار عشرية زائدة (.00):
//
// - USD: حتى 4 خانات عشرية عند وجود كسور، وحذف الأصفار العشرية المنتهية بـ .00
//   (مثال: 1625.00 -> 1,625 | 530.50 -> 530.5 | 530.1234 -> 530.1234).
// - SAR و EGP وبقية العملات: حتى خانتين عشريتين مع حذف .00 والأصفار الزائدة
//   (مثال: 425.00 -> 425 | 139.80 -> 139.8 | 79.24 -> 79.24).

String _formatClean(double price, int maxDigits) {
  final format = NumberFormat('#,##0', 'en-US')
    ..minimumFractionDigits = 0
    ..maximumFractionDigits = maxDigits;
  return format.format(price);
}

/// تنسيق السعر في بطاقات عدن مع حذف الأصفار العشرية الزائدة (.00).
String formatCurrencyPrice(double price, String currencyCode) {
  if (currencyCode == 'USD') {
    return _formatClean(price, 4);
  }
  return _formatClean(price, 2);
}

/// تنسيق السعر في بطاقات صنعاء مع حذف الأصفار العشرية الزائدة (.00).
String formatSanaaCurrencyPrice(double price, String currencyCode) {
  if (currencyCode == 'USD') {
    return _formatClean(price, 4);
  }
  return _formatClean(price, 2);
}

/// تنسيق سعر الذهب بالفواصل مع حذف الأصفار العشرية الزائدة (.00).
String formatGoldPrice(double price) => _formatClean(price, 2);
