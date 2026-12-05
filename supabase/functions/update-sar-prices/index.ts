import { serve } from "https://deno.land/std@0.168.0/http/server.ts"
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

interface RatePair {
  buy: number
  sell: number
  method: string
}

const TARGET_URL = 'https://ye-rial.com/currencies/aden/'

// نطاقات منطقية للتحقق من صحة أسعار عدن ومنع حفظ أي قيم مشوهة (مثل 2.00 أو 2026)
const ADEN_RANGES: Record<'SAR' | 'USD', { min: number; max: number }> = {
  SAR: { min: 100, max: 2000 },
  USD: { min: 400, max: 6000 },
}

/** تنظيف الرقم وتحويل الأرقام العربية وحذف الأصفار العشرية الزائدة (.00) */
function cleanAndParseNumber(numStr: string | number | null | undefined): number {
  if (typeof numStr === 'number') {
    return Number.isFinite(numStr) ? Math.round(numStr * 100) / 100 : 0
  }
  if (!numStr) return 0

  const normalized = String(numStr)
    .replace(/[٠-٩]/g, (d) => '٠١٢٣٤٥٦٧٨٩'.indexOf(d).toString())
    .replace(/[٫]/g, '.')
    .replace(/[,،\s]/g, '')
    .trim()

  const value = parseFloat(normalized)
  if (!Number.isFinite(value)) return 0
  return Math.round(value * 100) / 100
}

/** التحقق من منطقية سعر الشراء والبيع ونسبة الهامش */
function isValidAdenRate(code: 'SAR' | 'USD', buy: number, sell: number): boolean {
  const range = ADEN_RANGES[code]
  if (!Number.isFinite(buy) || !Number.isFinite(sell)) return false
  if (buy < range.min || buy > range.max) return false
  if (sell < range.min || sell > range.max) return false
  if (buy > sell) return false
  // الهامش الحقيقي لا يتجاوز 25% بين الشراء والبيع
  if ((sell - buy) / buy > 0.25) return false
  return true
}

/**
 * الطبقة 1 (الأساسية): استخراج الأسعار من بطاقات ye-rial.com الدلالية (yr-quote-tile)
 * حيث يحمل كل من سعر الشراء والبيع عنصر <data value="..."> داخل yr-num--buy و yr-num--sell.
 */
function extractFromQuoteTiles(html: string): Partial<Record<'SAR' | 'USD', RatePair>> {
  const result: Partial<Record<'SAR' | 'USD', RatePair>> = {}
  const tiles = html.split(/<div[^>]*class=["'][^"']*yr-quote-tile[^"']*["'][^>]*>/i).slice(1)

  for (const rawTile of tiles) {
    // قصر الفحص على البطاقة الحالية فقط
    const tile = rawTile.slice(0, 3500)

    let code: 'SAR' | 'USD' | null = null
    if (
      /href=["'][^"']*\/currencies\/aden\/sar\/?["']/i.test(tile) ||
      />\s*SAR\s*\/\s*YER-A\s*</i.test(tile) ||
      /class=["'][^"']*yr-inst-name[^"']*["'][^>]*>\s*الريال\s+السعودي\s*</i.test(tile)
    ) {
      code = 'SAR'
    } else if (
      /href=["'][^"']*\/currencies\/aden\/usd\/?["']/i.test(tile) ||
      />\s*USD\s*\/\s*YER-A\s*</i.test(tile) ||
      /class=["'][^"']*yr-inst-name[^"']*["'][^>]*>\s*الدولار\s+الأمريكي\s*</i.test(tile)
    ) {
      code = 'USD'
    }

    if (!code || result[code]) continue

    const buyMatch =
      tile.match(/yr-num--buy[^>]*>[\s\S]*?<data[^>]*value=["']([^"']+)["']/i) ||
      tile.match(/yr-price-cell--buy[\s\S]{0,400}?<data[^>]*value=["']([^"']+)["']/i) ||
      tile.match(/yr-num--buy[^>]*>\s*(?:<[^>]+>)*\s*([0-9٠-٩,.]+)/i)

    const sellMatch =
      tile.match(/yr-num--sell[^>]*>[\s\S]*?<data[^>]*value=["']([^"']+)["']/i) ||
      tile.match(/yr-price-cell--sell[\s\S]{0,400}?<data[^>]*value=["']([^"']+)["']/i) ||
      tile.match(/yr-num--sell[^>]*>\s*(?:<[^>]+>)*\s*([0-9٠-٩,.]+)/i)

    if (buyMatch?.[1] && sellMatch?.[1]) {
      const buy = cleanAndParseNumber(buyMatch[1])
      const sell = cleanAndParseNumber(sellMatch[1])
      if (isValidAdenRate(code, buy, sell)) {
        result[code] = { buy, sell, method: 'html-quote-tile' }
      }
    }
  }

  return result
}

/**
 * الطبقة 2 (الاحتياطية): استخراج الأسعار من البيانات المهيكلة JSON-LD (ExchangeRateSpecification)
 * الموجودة داخل <script type="application/ld+json"> في صفحة الموقع.
 */
function extractFromJsonLd(html: string): Partial<Record<'SAR' | 'USD', RatePair>> {
  const result: Partial<Record<'SAR' | 'USD', RatePair>> = {}
  const scriptRegex = /<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi

  const visit = (node: unknown) => {
    if (!node || typeof node !== 'object') return
    if (Array.isArray(node)) {
      for (const item of node) visit(item)
      return
    }

    const obj = node as Record<string, unknown>
    if (obj['@type'] === 'ExchangeRateSpecification') {
      const currency = String(obj['currency'] ?? '').toUpperCase()
      const identifier = String(obj['identifier'] ?? '').toUpperCase()
      const url = String(obj['url'] ?? '').toLowerCase()

      // التأكد أنه يخص عدن (YER-A أو /aden/)
      const isAden = identifier.includes('YER-A') || url.includes('/aden/')
      if (isAden && (currency === 'SAR' || currency === 'USD') && !result[currency]) {
        let buy = 0
        let sell = 0

        // أولاً: من نص الوصف الدقيق (شراء: X، بيع: Y)
        const desc = String(obj['disambiguatingDescription'] ?? '')
        const descMatch = desc.match(/شراء:\s*([0-9٠-٩,.]+)[\s،,]+بيع:\s*([0-9٠-٩,.]+)/)
        if (descMatch?.[1] && descMatch?.[2]) {
          buy = cleanAndParseNumber(descMatch[1])
          sell = cleanAndParseNumber(descMatch[2])
        }

        // ثانياً: من currentExchangeRate.price (البيع) - exchangeRateSpread.value (الهامش)
        if (!isValidAdenRate(currency, buy, sell)) {
          const currentRate = obj['currentExchangeRate'] as Record<string, unknown> | undefined
          const spreadObj = obj['exchangeRateSpread'] as Record<string, unknown> | undefined
          const sellVal = cleanAndParseNumber(currentRate?.['price'] as number | string | undefined)
          const spreadVal = cleanAndParseNumber(spreadObj?.['value'] as number | string | undefined)
          if (sellVal > 0 && spreadVal >= 0) {
            sell = sellVal
            buy = cleanAndParseNumber(sellVal - spreadVal)
          }
        }

        if (isValidAdenRate(currency, buy, sell)) {
          result[currency] = { buy, sell, method: 'json-ld' }
        }
      }
    }

    for (const val of Object.values(obj)) {
      if (val && typeof val === 'object') visit(val)
    }
  }

  for (const match of html.matchAll(scriptRegex)) {
    try {
      const parsed = JSON.parse(match[1].trim())
      visit(parsed)
    } catch {
      // تجاهل أي كتلة JSON-LD غير صالحة
    }
  }

  return result
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const supabaseClient = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
    )

    console.log(`🚀 بدء تحديث أسعار SAR و USD لعدن من ${TARGET_URL}`)

    const response = await fetch(TARGET_URL, {
      headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'ar,en-US;q=0.8',
        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache',
        'Referer': 'https://ye-rial.com/',
      },
    })

    if (!response.ok) {
      throw new Error(`HTTP خطأ! الحالة: ${response.status}`)
    }

    const html = await response.text()
    console.log(`✅ تم جلب HTML بنجاح (${html.length} حرف)، بدء الاستخراج الدقيق...`)

    const tileRates = extractFromQuoteTiles(html)
    const jsonLdRates = extractFromJsonLd(html)

    const sarRate = tileRates.SAR ?? jsonLdRates.SAR ?? null
    const usdRate = tileRates.USD ?? jsonLdRates.USD ?? null

    const updates: string[] = []

    // تحديث عدن فقط (لا نلمس أسعار صنعاء أبداً؛ لصنعاء دالتها الخاصة ye-rial.com/currencies/sanaa/)
    if (sarRate) {
      console.log(`🏦 SAR (عدن) [${sarRate.method}]: شراء ${sarRate.buy}, بيع ${sarRate.sell}`)
      const { error } = await supabaseClient
        .from('exchange_rates')
        .update({
          buy_price: sarRate.buy,
          sell_price: sarRate.sell,
          updated_at: new Date().toISOString(),
        })
        .eq('currency_code', 'SAR')
        .eq('city', 'عدن')

      if (error) {
        console.error('❌ خطأ في تحديث SAR لعدن:', error)
      } else {
        console.log('✅ تم تحديث SAR بنجاح لعدن')
        updates.push('SAR-عدن')
      }
    } else {
      console.error('⚠️ تعذّر استخراج سعر SAR صحيح لعدن — تم الحفاظ على السعر السابق دون تخريب')
    }

    if (usdRate) {
      console.log(`💵 USD (عدن) [${usdRate.method}]: شراء ${usdRate.buy}, بيع ${usdRate.sell}`)
      const { error } = await supabaseClient
        .from('exchange_rates')
        .update({
          buy_price: usdRate.buy,
          sell_price: usdRate.sell,
          updated_at: new Date().toISOString(),
        })
        .eq('currency_code', 'USD')
        .eq('city', 'عدن')

      if (error) {
        console.error('❌ خطأ في تحديث USD لعدن:', error)
      } else {
        console.log('✅ تم تحديث USD بنجاح لعدن')
        updates.push('USD-عدن')
      }
    } else {
      console.error('⚠️ تعذّر استخراج سعر USD صحيح لعدن — تم الحفاظ على السعر السابق دون تخريب')
    }

    return new Response(
      JSON.stringify({
        success: updates.length > 0,
        message: updates.length > 0
          ? 'تم تحديث أسعار SAR و USD لعدن بنجاح'
          : 'لم يتم العثور على أسعار صالحة في المصدر',
        updates,
        extractedPrices: {
          SAR: sarRate ? { buy: sarRate.buy, sell: sarRate.sell, method: sarRate.method } : null,
          USD: usdRate ? { buy: usdRate.buy, sell: usdRate.sell, method: usdRate.method } : null,
        },
        timestamp: new Date().toISOString(),
        source: TARGET_URL,
        version: '3.0 - Semantic + JSON-LD',
      }),
      {
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        status: updates.length > 0 ? 200 : 422,
      }
    )
  } catch (error) {
    console.error('❌ خطأ في تحديث أسعار SAR و USD لعدن:', error)
    return new Response(
      JSON.stringify({
        success: false,
        error: error instanceof Error ? error.message : 'Unknown error',
        timestamp: new Date().toISOString(),
        source: TARGET_URL,
      }),
      {
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        status: 500,
      }
    )
  }
})
