// kelviq.config.ts - pricing-as-code for Miri on Kelviq.
// Localized across all 130 supported currencies with clean regional denominations.
// Sync with: npx -y @kelviq/cli push --dry-run
import { product, feature, plan } from '@kelviq/cli/config';

export const miri = product({
  identifier: 'miri',
  name: 'Miri',
  description:
    'Native scrolling window manager for macOS 15+ on Apple silicon. One-time lifetime license with automatic updates and Mac-to-Mac transfers.',
  taxCode: 'software',
});

export const scrollingWm = feature({
  identifier: 'scrolling-wm',
  name: 'Scrolling window manager',
  description: 'Full scrolling strip, stacks, trackpad swipes, drag-to-tile, and multi-monitor support.',
  type: 'BOOLEAN',
});

export const lifetimeUpdates = feature({
  identifier: 'lifetime-updates',
  name: 'Lifetime updates',
  description: 'Every future Miri update delivered automatically via Sparkle.',
  type: 'BOOLEAN',
});

export const macActivations = feature({
  identifier: 'mac-activations',
  name: 'Mac activations',
  description: 'Number of Macs that can be activated simultaneously with one license key.',
  type: 'CUSTOMIZABLE',
  featureDetails: {
    units: {
      singular: 'Mac',
      plural: 'Macs',
    },
  },
});

// [1 Mac, 3 Macs, 5 Macs, 20 Macs]
const LOCALIZED_PRICES: Record<string, readonly [number, number, number, number]> = {
  AED: [49.99, 89.99, 144.99, 499],
  AFN: [949, 1649, 2649, 9300],
  ALL: [1149, 2049, 3299, 11600],
  AMD: [5000, 9000, 14500, 50000],
  ANG: [24.99, 44.99, 69.99, 249.99],
  AOA: [13000, 23000, 37000, 130000],
  ARS: [23000, 41000, 65000, 225000],
  AUD: [20.99, 37.99, 59.99, 209.99],
  AWG: [24.99, 44.99, 69.99, 249.99],
  AZN: [23.99, 41.99, 69.99, 239.99],
  BAM: [24.99, 44.99, 69.99, 249.99],
  BBD: [27.99, 49.99, 79.99, 279.99],
  BDT: [1749, 3099, 4999, 17500],
  BIF: [42000, 75000, 120000, 420000],
  BMD: [13.99, 24.99, 39.99, 139.99],
  BND: [17.99, 31.99, 49.99, 179.99],
  BOB: [169.99, 299.99, 479.99, 1699],
  BRL: [79.99, 144.99, 229.99, 799],
  BSD: [13.99, 24.99, 39.99, 139.99],
  BWP: [204.99, 364.99, 599, 2049],
  BZD: [27.99, 49.99, 79.99, 279.99],
  CAD: [19.99, 34.99, 54.99, 199.99],
  CDF: [32000, 57000, 92000, 320000],
  CHF: [11.99, 20.99, 33.99, 119.99],
  CLP: [14500, 26000, 41000, 145000],
  CNY: [94.99, 169.99, 269.99, 949],
  COP: [49000, 88000, 140000, 490000],
  CRC: [6000, 11000, 17500, 62000],
  CVE: [1399, 2549, 4049, 14200],
  CZK: [314.99, 549, 899, 3149],
  DJF: [2500, 4400, 7000, 25000],
  DKK: [94.99, 169.99, 274.99, 949],
  DOP: [849, 1549, 2449, 8600],
  DZD: [1949, 3449, 5500, 19300],
  EGP: [749, 1349, 2149, 7600],
  ETB: [2249, 4049, 6500, 22700],
  EUR: [12.99, 22.99, 36.99, 129.99],
  FJD: [31.99, 54.99, 89.99, 319.99],
  FKP: [10.99, 18.99, 29.99, 104.99],
  GBP: [10.99, 18.99, 29.99, 104.99],
  GEL: [35.99, 64.99, 104.99, 359.99],
  GIP: [10.99, 18.99, 29.99, 104.99],
  GMD: [1049, 1849, 2999, 10500],
  GNF: [125000, 220000, 355000, 1240000],
  GTQ: [104.99, 189.99, 304.99, 1049],
  GYD: [2949, 5200, 8400, 29400],
  HKD: [109.99, 194.99, 314.99, 1099],
  HNL: [379.99, 699, 1099, 3799],
  HTG: [1849, 3249, 5200, 18300],
  HUF: [4800, 8500, 13500, 48000],
  IDR: [255000, 460000, 730000, 2550000],
  ILS: [45.99, 79.99, 129.99, 459.99],
  INR: [1299, 2299, 3699, 13000],
  ISK: [1800, 3200, 5000, 17500],
  JMD: [2199, 3949, 6300, 22100],
  JPY: [2200, 4000, 6500, 22000],
  KES: [1799, 3249, 5200, 18200],
  KGS: [1199, 2199, 3499, 12200],
  KHR: [57000, 100000, 165000, 570000],
  KMF: [6500, 11500, 18000, 63000],
  KRW: [18500, 33000, 53000, 185000],
  KYD: [11.99, 20.99, 32.99, 114.99],
  KZT: [6500, 11500, 18500, 65000],
  LAK: [315000, 560000, 900000, 3150000],
  LBP: [1250000, 2250000, 3600000, 12550000],
  LKR: [4700, 8500, 13500, 47000],
  LRD: [2299, 4099, 6500, 22800],
  LSL: [244.99, 434.99, 699, 2449],
  MAD: [139.99, 254.99, 404.99, 1399],
  MDL: [259.99, 464.99, 749, 2599],
  MGA: [65000, 115000, 185000, 650000],
  MKD: [799, 1399, 2249, 8000],
  MMK: [29000, 52000, 84000, 295000],
  MNT: [51000, 91000, 145000, 510000],
  MOP: [114.99, 199.99, 319.99, 1149],
  MUR: [649, 1149, 1849, 6600],
  MVR: [214.99, 384.99, 599, 2149],
  MWK: [24000, 44000, 70000, 245000],
  MXN: [279.99, 499.99, 799, 2799],
  MYR: [59.99, 104.99, 164.99, 599],
  MZN: [899, 1599, 2549, 8900],
  NAD: [244.99, 434.99, 699, 2449],
  NGN: [19000, 34000, 55000, 190000],
  NIO: [499, 899, 1449, 5200],
  NOK: [139.99, 244.99, 394.99, 1399],
  NPR: [2049, 3699, 5900, 20700],
  NZD: [25.99, 45.99, 74.99, 259.99],
  PAB: [13.99, 24.99, 39.99, 139.99],
  PEN: [48.99, 84.99, 139.99, 489.99],
  PGK: [64.99, 109.99, 179.99, 649],
  PHP: [899, 1599, 2549, 9000],
  PKR: [3900, 7000, 11000, 39000],
  PLN: [54.99, 104.99, 164.99, 549],
  PYG: [88000, 155000, 250000, 880000],
  QAR: [49.99, 89.99, 144.99, 499],
  RON: [69.99, 124.99, 199.99, 699],
  RSD: [1499, 2699, 4349, 15200],
  RWF: [21000, 37000, 60000, 210000],
  SAR: [49.99, 94.99, 149.99, 499],
  SBD: [114.99, 199.99, 319.99, 1149],
  SCR: [194.99, 349.99, 549, 1949],
  SEK: [144.99, 259.99, 414.99, 1449],
  SGD: [17.99, 31.99, 49.99, 179.99],
  SHP: [10.99, 18.99, 29.99, 104.99],
  SLE: [319.99, 549, 899, 3199],
  SOS: [8000, 14500, 23000, 80000],
  SRD: [499, 949, 1499, 5200],
  SZL: [244.99, 434.99, 699, 2449],
  THB: [474.99, 849, 1349, 4799],
  TJS: [129.99, 229.99, 369.99, 1299],
  TOP: [33.99, 59.99, 94.99, 339.99],
  TRY: [699, 1249, 2049, 7100],
  TTD: [94.99, 169.99, 269.99, 949],
  TWD: [460, 820, 1300, 4600],
  TZS: [38000, 67000, 105000, 375000],
  UAH: [649, 1099, 1799, 6300],
  UGX: [57000, 100000, 165000, 570000],
  USD: [13.99, 24.99, 39.99, 139.99],
  UYU: [549, 999, 1649, 5700],
  UZS: [170000, 300000, 480000, 1690000],
  VND: [365000, 650000, 1040000, 3650000],
  VUV: [1700, 3100, 4900, 17000],
  WST: [38.99, 69.99, 114.99, 394.99],
  XAF: [8500, 15000, 24000, 84000],
  XCD: [37.99, 69.99, 109.99, 379.99],
  XOF: [8500, 15000, 24000, 84000],
  XPF: [1500, 2700, 4400, 15500],
  YER: [3299, 5900, 9500, 33200],
  ZAR: [244.99, 434.99, 699, 2449],
  ZMW: [299.99, 549, 849, 2999],
};

function oneTimePrices(tierIndex: 0 | 1 | 2 | 3) {
  return Object.entries(LOCALIZED_PRICES).map(([currency, amounts]) => ({
    priceType: 'PAID' as const,
    currency,
    freeTrial: false,
    trialPeriod: 0,
    enabled: true,
    taxBehavior: 'INCLUSIVE' as const,
    chargeCatalogPrice: [
      {
        feature: null,
        priceModel: 'FLAT',
        paymentType: 'ADVANCE_COMMITMENT',
        reset: 'NEVER',
        charges: [{ chargePeriod: 'ONE_TIME', priceData: { amount: amounts[tierIndex] } }],
      },
    ],
  }));
}

function miriPlan(opts: {
  identifier: string;
  name: string;
  description: string;
  activations: number;
  tierIndex: 0 | 1 | 2 | 3;
}) {
  return plan({
    identifier: opts.identifier,
    name: opts.name,
    description: opts.description,
    product: 'miri',
    license: {
      enabled: true,
      activationLimitEnabled: true,
      activationLimit: opts.activations,
      hasExpiry: false,
    },
    entitlements: [
      { feature: 'scrolling-wm', value: true },
      { feature: 'lifetime-updates', value: true },
      { feature: 'mac-activations', value: opts.activations },
    ],
    prices: oneTimePrices(opts.tierIndex),
  });
}

export const miri1Mac = miriPlan({
  identifier: 'miri-1-mac',
  name: '1 Mac License',
  description: 'Lifetime license for 1 Mac. Free updates forever.',
  activations: 1,
  tierIndex: 0,
});

export const miri3Macs = miriPlan({
  identifier: 'miri-3-macs',
  name: '3 Macs License',
  description: 'Lifetime license for up to 3 Macs (cheaper than 2). Free updates forever.',
  activations: 3,
  tierIndex: 1,
});

export const miri5Macs = miriPlan({
  identifier: 'miri-5-macs',
  name: '5 Macs License',
  description: 'Lifetime license for up to 5 Macs. Free updates forever.',
  activations: 5,
  tierIndex: 2,
});

export const miri20Macs = miriPlan({
  identifier: 'miri-20-macs',
  name: '20 Macs Team License',
  description: 'Lifetime license for up to 20 Macs (price of 10). Free updates forever.',
  activations: 20,
  tierIndex: 3,
});
