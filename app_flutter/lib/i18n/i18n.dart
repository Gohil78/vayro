// Tiny i18n, a port of js/i18n.js: English is the source language and the
// dictionary key. t('Settings') → 'સેટિંગ્સ' when Gujarati is chosen.
// {name} placeholders are filled from the second argument; missing
// translations fall back to English.
//
// assets/i18n/gu.json and hi.json are generated from the website's
// js/i18n-dict.js (same keys), and app_gu.json / app_hi.json hold the few
// strings that exist only in the app.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/secure_store.dart';

class Lang {
  const Lang(this.code, this.name);
  final String code;
  final String name;
}

const langs = [
  Lang('en', 'English'),
  Lang('gu', 'ગુજરાતી (Gujarati)'),
  Lang('hi', 'हिन्दी (Hindi)'),
];

class I18n {
  static const _key = 'vayro.lang';
  static Map<String, String> _dict = const {};

  /// Current language code; listen to rebuild the app when it changes.
  static final ValueNotifier<String> lang = ValueNotifier('en');

  /// Locale tag for dates and times (intl), like locale() on the web.
  static String? get dateLocale => switch (lang.value) {
        'gu' => 'gu',
        'hi' => 'hi',
        _ => null,
      };

  static Future<void> init() async {
    var code = await SecureStore.read(_key) ?? 'en';
    if (!langs.any((l) => l.code == code)) code = 'en';
    await _load(code);
  }

  static Future<void> setLang(String code) async {
    if (!langs.any((l) => l.code == code)) return;
    await SecureStore.write(_key, code);
    await _load(code);
  }

  static Future<void> _load(String code) async {
    final d = <String, String>{};
    if (code != 'en') {
      for (final f in ['assets/i18n/$code.json', 'assets/i18n/app_$code.json']) {
        try {
          d.addAll((jsonDecode(await rootBundle.loadString(f)) as Map).cast<String, String>());
        } catch (_) {}
      }
    }
    _dict = d;
    lang.value = code;
  }

  /// For tests.
  @visibleForTesting
  static void use(String code, Map<String, String> dict) {
    _dict = dict;
    lang.value = code;
  }

  static String langName([String? code]) => langs.firstWhere((l) => l.code == (code ?? lang.value), orElse: () => langs.first).name;
}

String t(String s, [Map<String, Object?>? vars]) {
  var r = I18n.lang.value != 'en' ? (I18n._dict[s] ?? s) : s;
  if (vars != null) r = r.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => '${vars[m[1]] ?? ''}');
  return r;
}
