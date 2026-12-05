import 'package:aden_currency_flutter/core/utils/currency_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatCurrencyPrice (بطاقات عدن)', () {
    test('USD: حذف الأصفار العشرية الزائدة (.00) مع إبقاء الكسور الحقيقية', () {
      expect(formatCurrencyPrice(1613.00, 'USD'), '1,613');
      expect(formatCurrencyPrice(1625.00, 'USD'), '1,625');
      expect(formatCurrencyPrice(530.5, 'USD'), '530.5');
      expect(formatCurrencyPrice(530.1234, 'USD'), '530.1234');
      expect(formatCurrencyPrice(530, 'USD'), '530');
    });

    test('SAR: حذف .00 مع إبقاء الكسور الحقيقية', () {
      expect(formatCurrencyPrice(425.00, 'SAR'), '425');
      expect(formatCurrencyPrice(430.00, 'SAR'), '430');
      expect(formatCurrencyPrice(140.25, 'SAR'), '140.25');
      expect(formatCurrencyPrice(139.80, 'SAR'), '139.8');
    });

    test('EGP: حذف .00 مع إبقاء الكسور الحقيقية', () {
      expect(formatCurrencyPrice(79.00, 'EGP'), '79');
      expect(formatCurrencyPrice(80.00, 'EGP'), '80');
      expect(formatCurrencyPrice(79.24, 'EGP'), '79.24');
    });

    test('عملات أخرى: من 0 إلى خانتين مع فواصل الآلاف', () {
      expect(formatCurrencyPrice(1500, 'OMR'), '1,500');
      expect(formatCurrencyPrice(148.1, 'AED'), '148.1');
    });
  });

  group('formatSanaaCurrencyPrice (بطاقات صنعاء)', () {
    test('USD: حذف .00 مع إبقاء الكسور الحقيقية', () {
      expect(formatSanaaCurrencyPrice(531.00, 'USD'), '531');
      expect(formatSanaaCurrencyPrice(250.5, 'USD'), '250.5');
    });

    test('SAR و EGP في صنعاء: حذف .00', () {
      expect(formatSanaaCurrencyPrice(139.80, 'SAR'), '139.8');
      expect(formatSanaaCurrencyPrice(140.10, 'SAR'), '140.1');
      expect(formatSanaaCurrencyPrice(79.00, 'EGP'), '79');
    });
  });

  test('formatGoldPrice: فواصل آلاف وحذف .00', () {
    expect(formatGoldPrice(125000.00), '125,000');
    expect(formatGoldPrice(98500.5), '98,500.5');
  });
}
