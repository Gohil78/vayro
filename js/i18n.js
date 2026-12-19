// Tiny i18n: English is the source language and the dictionary key.
// t('Settings') → 'સેટિંગ્સ' when Gujarati is chosen. {name} placeholders are
// filled from the second argument. Missing translations fall back to English.
import { GU, HI } from './i18n-dict.js';

const KEY = 'hush.lang';
export const LANGS = [
  { code: 'en', name: 'English' },
  { code: 'gu', name: 'ગુજરાતી (Gujarati)' },
  { code: 'hi', name: 'हिन्दी (Hindi)' },
];
const DICTS = { gu: GU, hi: HI };
let lang = (() => { try { return localStorage.getItem(KEY) || 'en'; } catch { return 'en'; } })();
if (!LANGS.some((l) => l.code === lang)) lang = 'en';
document.documentElement.lang = lang;

export const getLang = () => lang;
export function t(s, vars) {
  let r = (lang !== 'en' && DICTS[lang]?.[s]) || s;
  if (vars) r = r.replace(/\{(\w+)\}/g, (_, k) => (vars[k] ?? ''));
  return r;
}
/** Saves the choice and reloads so every screen is drawn again in the new language. */
export function setLang(code) {
  try { localStorage.setItem(KEY, code); } catch {}
  location.reload();
}
/** Locale tag for dates and times. */
export const locale = () => ({ en: undefined, gu: 'gu-IN', hi: 'hi-IN' }[lang]);
