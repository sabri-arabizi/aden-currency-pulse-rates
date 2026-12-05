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

const TARGET_URL = 'https://ye-rial.com/currencies/sanaa/'

// نطاقات منطقية لأسعار صنعاء (الطبعة القديمة) لمنع حفظ قيم خاطئة مثل رقم السنة 2026
const SANAA_RANGES: Record<'SAR' | 'USD', { min: number; max: number }> = {
  SAR: { min: 50, max: 500 },
  USD: { min: 200, max: 1500 },
}

/** تنظيف الرقم وتحويل الأرقام العربية وحذف الأصفار العشرية الزائدة (.00) */
function cleanNumber(numStr: string | number | null | undefined): number {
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

function isValidSanaaRate(code: 'SAR' | 'USD', buy: number, sell: number): boolean {
  const range = SANAA_RANGES[code]
  if (!Number.isFinite(buy) || !Number.isFinite(sell)) return false
  if (buy < range.min || buy > range.max) return false
  if (sell < range.min || sell > range.max) return false
  if (buy > sell) return false
  if ((sell - buy) / buy > 0.25) return false
  return true
}

/** الطبقة 1: استخراج الأسعار من بطاقات ye-rial.com/currencies/sanaa/ الدلالية */
function extractFromQuoteTiles(html: string): Partial<Record<'SAR' | 'USD', RatePair>> {
  const result: Partial<Record<'SAR' | 'USD', RatePair>> = {}
  const tiles = html.split(/<div[^>]*class=["'][^"']*yr-quote-tile[^"']*["'][^>]*>/i).slice(1)

  for (const rawTile of tiles) {
    const tile = rawTile.slice(0, 3500)

    let code: 'SAR' | 'USD' | null = null
    if (
      /href=["'][^"']*\/currencies\/sanaa\/sar\/?["']/i.test(tile) ||
      />\s*SAR\s*\/\s*YER-S\s*</i.test(tile) ||
      /class=["'][^"']*yr-inst-name[^"']*["'][^>]*>\s*الريال\s+السعودي\s*</i.test(tile)
    ) {
      code = 'SAR'
    } else if (
      /href=["'][^"']*\/currencies\/sanaa\/usd\/?["']/i.test(tile) ||
      />\s*USD\s*\/\s*YER-S\s*</i.test(tile) ||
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
      const buy = cleanNumber(buyMatch[1])
      const sell = cleanNumber(sellMatch[1])
      if (isValidSanaaRate(code, buy, sell)) {
        result[code] = { buy, sell, method: 'html-quote-tile' }
      }
    }
  }

  return result
}

/** الطبقة 2: احتياطي من JSON-LD (ExchangeRateSpecification) */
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

      const isSanaa = identifier.includes('YER-S') || url.includes('/sanaa/')
      if (isSanaa && (currency === 'SAR' || currency === 'USD') && !result[currency]) {
        let buy = 0
        let sell = 0

        const desc = String(obj['disambiguatingDescription'] ?? '')
        const descMatch = desc.match(/شراء:\s*([0-9٠-٩,.]+)[\s،,]+بيع:\s*([0-9٠-٩,.]+)/)
        if (descMatch?.[1] && descMatch?.[2]) {
          buy = cleanNumber(descMatch[1])
          sell = cleanNumber(descMatch[2])
        }

        if (!isValidSanaaRate(currency, buy, sell)) {
          const currentRate = obj['currentExchangeRate'] as Record<string, unknown> | undefined
          const spreadObj = obj['exchangeRateSpread'] as Record<string, unknown> | undefined
          const sellVal = cleanNumber(currentRate?.['price'] as number | string | undefined)
          const spreadVal = cleanNumber(spreadObj?.['value'] as number | string | undefined)
          if (sellVal > 0 && spreadVal >= 0) {
            sell = sellVal
            buy = cleanNumber(sellVal - spreadVal)
          }
        }

        if (isValidSanaaRate(currency, buy, sell)) {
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
      // تجاهل أي كتلة غير صالحة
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

    console.log(`🏛️ بدء تحديث أسعار الصرف لصنعاء من ${TARGET_URL}`)

    const response = await fetch(TARGET_URL, {
      headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'ar,en-US;q=0.8',
        'Cache-Control': 'no-cache',
        'Referer': 'https://ye-rial.com/',
      },
    })

    if (!response.ok) {
      throw new Error(`HTTP خطأ! الحالة: ${response.status}`)
    }

    const html = await response.text()
    console.log(`✅ تم جلب HTML من ${TARGET_URL} (${html.length} حرف)`)

    const tileRates = extractFromQuoteTiles(html)
    const jsonLdRates = extractFromJsonLd(html)

    const extracted: Record<'SAR' | 'USD', RatePair | null> = {
      SAR: tileRates.SAR ?? jsonLdRates.SAR ?? null,
      USD: tileRates.USD ?? jsonLdRates.USD ?? null,
    }

    const updates: string[] = []

    for (const code of ['SAR', 'USD'] as const) {
      const rate = extracted[code]
      if (!rate) {
        console.error(`⚠️ تعذّر استخراج سعر ${code} صحيح لصنعاء — تم الإبقاء على السعر السابق`)
        continue
      }

      console.log(`🏦 ${code} (صنعاء) [${rate.method}]: شراء ${rate.buy}, بيع ${rate.sell}`)
      const { error } = await supabaseClient
        .from('exchange_rates')
        .update({
          buy_price: rate.buy,
          sell_price: rate.sell,
          updated_at: new Date().toISOString(),
        })
        .eq('currency_code', code)
        .eq('city', 'صنعاء')

      if (error) {
        console.error(`❌ خطأ في تحديث ${code} لصنعاء:`, error)
      } else {
        updates.push(`${code}-صنعاء-updated`)
      }
    }

    return new Response(
      JSON.stringify({
        success: updates.length > 0,
        message: updates.length > 0
          ? 'تم تحديث أسعار الصرف لصنعاء بنجاح'
          : 'لم يتم العثور على أسعار صالحة لصنعاء في المصدر',
        updates,
        extractedPrices: {
          SAR: extracted.SAR ? { buy: extracted.SAR.buy, sell: extracted.SAR.sell, method: extracted.SAR.method } : null,
          USD: extracted.USD ? { buy: extracted.USD.buy, sell: extracted.USD.sell, method: extracted.USD.method } : null,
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
    console.error('❌ خطأ في تحديث أسعار صنعاء:', error)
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
