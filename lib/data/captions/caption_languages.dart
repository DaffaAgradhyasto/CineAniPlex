// World language catalog for Hybrid Realtime Lyric, Speech Caption & Auto-Translation.
// Supports `auto` detection and 100+ target languages (default: Bahasa Indonesia `id`).

class CaptionLanguage {
  const CaptionLanguage(this.code, this.name, this.nativeName, {this.rtl = false});

  final String code;
  final String name;
  final String nativeName;
  final bool rtl;

  String get display => nativeName == name ? name : '$nativeName ($name)';
}

abstract final class CaptionLanguages {
  static const auto = CaptionLanguage('auto', 'Auto Detect', 'Deteksi Otomatis');

  static const List<CaptionLanguage> targets = [
    CaptionLanguage('id', 'Indonesian', 'Bahasa Indonesia'),
    CaptionLanguage('en', 'English', 'English'),
    CaptionLanguage('ms', 'Malay', 'Bahasa Melayu'),
    CaptionLanguage('jv', 'Javanese', 'Basa Jawa'),
    CaptionLanguage('su', 'Sundanese', 'Basa Sunda'),
    CaptionLanguage('ja', 'Japanese', '日本語'),
    CaptionLanguage('ko', 'Korean', '한국어'),
    CaptionLanguage('zh-CN', 'Chinese (Simplified)', '简体中文'),
    CaptionLanguage('zh-TW', 'Chinese (Traditional)', '繁體中文'),
    CaptionLanguage('th', 'Thai', 'ไทย'),
    CaptionLanguage('vi', 'Vietnamese', 'Tiếng Việt'),
    CaptionLanguage('tl', 'Filipino / Tagalog', 'Filipino'),
    CaptionLanguage('es', 'Spanish', 'Español'),
    CaptionLanguage('fr', 'French', 'Français'),
    CaptionLanguage('de', 'German', 'Deutsch'),
    CaptionLanguage('pt', 'Portuguese', 'Português'),
    CaptionLanguage('it', 'Italian', 'Italiano'),
    CaptionLanguage('ru', 'Russian', 'Русский'),
    CaptionLanguage('ar', 'Arabic', 'العربية', rtl: true),
    CaptionLanguage('hi', 'Hindi', 'हिन्दी'),
    CaptionLanguage('tr', 'Turkish', 'Türkçe'),
    CaptionLanguage('nl', 'Dutch', 'Nederlands'),
    CaptionLanguage('pl', 'Polish', 'Polski'),
    CaptionLanguage('uk', 'Ukrainian', 'Українська'),
    CaptionLanguage('sv', 'Swedish', 'Svenska'),
    CaptionLanguage('no', 'Norwegian', 'Norsk'),
    CaptionLanguage('da', 'Danish', 'Dansk'),
    CaptionLanguage('fi', 'Finnish', 'Suomi'),
    CaptionLanguage('cs', 'Czech', 'Čeština'),
    CaptionLanguage('sk', 'Slovak', 'Slovenčina'),
    CaptionLanguage('ro', 'Romanian', 'Română'),
    CaptionLanguage('hu', 'Hungarian', 'Magyar'),
    CaptionLanguage('el', 'Greek', 'Ελληνικά'),
    CaptionLanguage('bg', 'Bulgarian', 'Български'),
    CaptionLanguage('hr', 'Croatian', 'Hrvatski'),
    CaptionLanguage('sr', 'Serbian', 'Српски'),
    CaptionLanguage('sl', 'Slovenian', 'Slovenščina'),
    CaptionLanguage('bs', 'Bosnian', 'Bosanski'),
    CaptionLanguage('mk', 'Macedonian', 'Македонски'),
    CaptionLanguage('sq', 'Albanian', 'Shqip'),
    CaptionLanguage('he', 'Hebrew', 'עברית', rtl: true),
    CaptionLanguage('fa', 'Persian', 'فارسی', rtl: true),
    CaptionLanguage('ur', 'Urdu', 'اردو', rtl: true),
    CaptionLanguage('ps', 'Pashto', 'پښتو', rtl: true),
    CaptionLanguage('ku', 'Kurdish', 'Kurdî'),
    CaptionLanguage('sd', 'Sindhi', 'سنڌي', rtl: true),
    CaptionLanguage('bn', 'Bengali', 'বাংলা'),
    CaptionLanguage('ta', 'Tamil', 'தமிழ்'),
    CaptionLanguage('te', 'Telugu', 'తెలుగు'),
    CaptionLanguage('ml', 'Malayalam', 'മലയാളം'),
    CaptionLanguage('kn', 'Kannada', 'ಕನ್ನಡ'),
    CaptionLanguage('mr', 'Marathi', 'मराठी'),
    CaptionLanguage('gu', 'Gujarati', 'ગુજરાતી'),
    CaptionLanguage('pa', 'Punjabi', 'ਪੰਜਾਬੀ'),
    CaptionLanguage('or', 'Odia', 'ଓଡ଼ିଆ'),
    CaptionLanguage('as', 'Assamese', 'অসমীয়া'),
    CaptionLanguage('ne', 'Nepali', 'नेपाली'),
    CaptionLanguage('si', 'Sinhala', 'සිංහල'),
    CaptionLanguage('my', 'Burmese', 'မြန်မာ'),
    CaptionLanguage('km', 'Khmer', 'ខ្មែរ'),
    CaptionLanguage('lo', 'Lao', 'ລາວ'),
    CaptionLanguage('mn', 'Mongolian', 'Монгол'),
    CaptionLanguage('kk', 'Kazakh', 'Қазақ'),
    CaptionLanguage('uz', 'Uzbek', 'Oʻzbek'),
    CaptionLanguage('ky', 'Kyrgyz', 'Кыргызча'),
    CaptionLanguage('tg', 'Tajik', 'Тоҷикӣ'),
    CaptionLanguage('tk', 'Turkmen', 'Türkmençe'),
    CaptionLanguage('az', 'Azerbaijani', 'Azərbaycan'),
    CaptionLanguage('ka', 'Georgian', 'ქართული'),
    CaptionLanguage('hy', 'Armenian', 'Հայերեն'),
    CaptionLanguage('be', 'Belarusian', 'Беларуская'),
    CaptionLanguage('lt', 'Lithuanian', 'Lietuvių'),
    CaptionLanguage('lv', 'Latvian', 'Latviešu'),
    CaptionLanguage('et', 'Estonian', 'Eesti'),
    CaptionLanguage('is', 'Icelandic', 'Íslenska'),
    CaptionLanguage('ga', 'Irish', 'Gaeilge'),
    CaptionLanguage('cy', 'Welsh', 'Cymraeg'),
    CaptionLanguage('gd', 'Scottish Gaelic', 'Gàidhlig'),
    CaptionLanguage('eu', 'Basque', 'Euskara'),
    CaptionLanguage('ca', 'Catalan', 'Català'),
    CaptionLanguage('gl', 'Galician', 'Galego'),
    CaptionLanguage('mt', 'Maltese', 'Malti'),
    CaptionLanguage('lb', 'Luxembourgish', 'Lëtzebuergesch'),
    CaptionLanguage('af', 'Afrikaans', 'Afrikaans'),
    CaptionLanguage('sw', 'Swahili', 'Kiswahili'),
    CaptionLanguage('am', 'Amharic', 'አማርኛ'),
    CaptionLanguage('so', 'Somali', 'Soomaali'),
    CaptionLanguage('ha', 'Hausa', 'Hausa'),
    CaptionLanguage('yo', 'Yoruba', 'Yorùbá'),
    CaptionLanguage('ig', 'Igbo', 'Igbo'),
    CaptionLanguage('zu', 'Zulu', 'isiZulu'),
    CaptionLanguage('xh', 'Xhosa', 'isiXhosa'),
    CaptionLanguage('st', 'Sesotho', 'Sesotho'),
    CaptionLanguage('sn', 'Shona', 'chiShona'),
    CaptionLanguage('ny', 'Chichewa', 'Chichewa'),
    CaptionLanguage('mg', 'Malagasy', 'Malagasy'),
    CaptionLanguage('rw', 'Kinyarwanda', 'Ikinyarwanda'),
    CaptionLanguage('ht', 'Haitian Creole', 'Kreyòl ayisyen'),
    CaptionLanguage('ceb', 'Cebuano', 'Cebuano'),
    CaptionLanguage('hmn', 'Hmong', 'Hmoob'),
    CaptionLanguage('haw', 'Hawaiian', 'ʻŌlelo Hawaiʻi'),
    CaptionLanguage('mi', 'Maori', 'Te Reo Māori'),
    CaptionLanguage('sm', 'Samoan', 'Gagana Samoa'),
    CaptionLanguage('yi', 'Yiddish', 'ייִדיש', rtl: true),
    CaptionLanguage('la', 'Latin', 'Latina'),
    CaptionLanguage('eo', 'Esperanto', 'Esperanto'),
    CaptionLanguage('bho', 'Bhojpuri', 'भोजपुरी'),
    CaptionLanguage('mai', 'Maithili', 'मैथिली'),
  ];

  static final List<CaptionLanguage> sources = [auto, ...targets];

  static CaptionLanguage byCode(String code) {
    final norm = code.trim().toLowerCase();
    if (norm == 'auto' || norm.isEmpty) return auto;
    for (final lang in targets) {
      if (lang.code.toLowerCase() == norm) return lang;
    }
    return const CaptionLanguage('id', 'Indonesian', 'Bahasa Indonesia');
  }

  /// BCP-47 locale tag suitable for Android SpeechRecognizer / Web Speech API.
  static String toSpeechLocale(String code) => switch (code.toLowerCase()) {
    'id' => 'id-ID',
    'en' => 'en-US',
    'ms' => 'ms-MY',
    'jv' => 'jv-ID',
    'su' => 'su-ID',
    'ja' => 'ja-JP',
    'ko' => 'ko-KR',
    'zh-cn' => 'zh-CN',
    'zh-tw' => 'zh-TW',
    'th' => 'th-TH',
    'vi' => 'vi-VN',
    'tl' => 'fil-PH',
    'es' => 'es-ES',
    'fr' => 'fr-FR',
    'de' => 'de-DE',
    'pt' => 'pt-BR',
    'it' => 'it-IT',
    'ru' => 'ru-RU',
    'ar' => 'ar-SA',
    'hi' => 'hi-IN',
    'tr' => 'tr-TR',
    'nl' => 'nl-NL',
    'pl' => 'pl-PL',
    'uk' => 'uk-UA',
    _ => code,
  };
}
