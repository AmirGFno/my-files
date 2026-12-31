/// Persian (fa) and English (en) UI strings.
///
/// Usage: `S.t('keyReady')` or `S.t('members', {'n': '3'})`.
/// The active language is set by the app controller. Unknown keys are
/// returned as-is, so a missing translation is easy to spot.
class S {
  S._();

  static String _language = 'fa';

  static String get language => _language;

  static void setLanguage(String lang) {
    _language = lang == 'en' ? 'en' : 'fa';
  }

  static String t(String key, [Map<String, String> args = const {}]) {
    final entry = _table[key];
    var text = entry == null ? key : (entry[_language] ?? entry['en'] ?? key);
    args.forEach((name, value) {
      text = text.replaceAll('{$name}', value);
    });
    return text;
  }

  static const Map<String, Map<String, String>> _table = {
    'appTitle': {'fa': 'چت محلی', 'en': 'Local Chat'},
    'setupTitle': {'fa': 'راه‌اندازی اولیه', 'en': 'First-time setup'},
    'setupIntro': {
      'fa': 'آدرس سرور، نام نمایشی و ظاهر برنامه را انتخاب کنید. بعد از اتصال موفق ذخیره می‌شوند.',
      'en': 'Choose the server address, display name and appearance. They are saved after a successful connection.',
    },
    'settingsTitle': {'fa': 'تنظیمات', 'en': 'Settings'},
    'hostLabel': {'fa': 'آدرس هاست', 'en': 'Host address'},
    'nameLabel': {'fa': 'نام نمایشی', 'en': 'Display name'},
    'themeLabel': {'fa': 'تم', 'en': 'Theme'},
    'languageLabel': {'fa': 'زبان', 'en': 'Language'},
    'themeHacker': {'fa': 'هکری', 'en': 'Hacker'},
    'themeClean': {'fa': 'تمیز', 'en': 'Clean'},
    'langFa': {'fa': 'فارسی', 'en': 'Persian'},
    'langEn': {'fa': 'English', 'en': 'English'},
    'connectAndSave': {'fa': 'اتصال و ذخیره', 'en': 'Connect & save'},
    'saveAndReconnect': {'fa': 'ذخیره و اتصال مجدد', 'en': 'Save & reconnect'},
    'connecting': {'fa': 'در حال اتصال به سرور...', 'en': 'Connecting to server...'},
    'startingLocalServer': {'fa': 'در حال اجرای سرور محلی...', 'en': 'Starting local server...'},
    'connectFailed': {'fa': 'اتصال برقرار نشد.', 'en': 'Could not connect.'},
    'disconnectedByUser': {'fa': 'اتصال قطع شد.', 'en': 'Disconnected.'},
    'connectionLost': {'fa': 'ارتباط با سرور قطع شد.', 'en': 'Connection to the server was lost.'},
    'keyStoreFailed': {
      'fa': 'دسترسی به حافظهٔ امن دستگاه ممکن نشد.',
      'en': 'Could not access the secure storage on this device.',
    },
    'retry': {'fa': 'تلاش مجدد', 'en': 'Retry'},
    'editSettings': {'fa': 'ویرایش تنظیمات', 'en': 'Edit settings'},
    'nameRequired': {'fa': 'نام نمایشی را وارد کنید.', 'en': 'Enter a display name.'},
    'hostRequired': {'fa': 'آدرس هاست را وارد کنید.', 'en': 'Enter the host address.'},
    'localAddressTitle': {
      'fa': 'آدرس این دستگاه برای دیگران',
      'en': 'This device’s address for others',
    },
    'copy': {'fa': 'کپی', 'en': 'Copy'},
    'copied': {'fa': 'کپی شد', 'en': 'Copied'},
    'localServerNotBundled': {
      'fa': 'سرور همراه برنامه پیدا نشد. سرور را دستی اجرا کنید.',
      'en': 'Bundled server not found. Start the server manually.',
    },
    'nodeMissing': {
      'fa': 'اجرای سرور ناموفق بود (Node.js نصب است؟): {error}',
      'en': 'Could not start the server (is Node.js installed?): {error}',
    },
    'hostTimeout': {
      'fa': 'سرور پاسخ نداد. آدرس و اتصال شبکه را بررسی کنید.',
      'en': 'The server did not respond. Check the address and network.',
    },
    'localServerTimeout': {
      'fa': 'سرور محلی در زمان مقرر آماده نشد.',
      'en': 'The local server did not start in time.',
    },
    'roomsTitle': {'fa': 'روم‌های فعال', 'en': 'Active rooms'},
    'refresh': {'fa': 'به‌روزرسانی', 'en': 'Refresh'},
    'settings': {'fa': 'تنظیمات', 'en': 'Settings'},
    'disconnect': {'fa': 'قطع اتصال', 'en': 'Disconnect'},
    'noRooms': {
      'fa': 'روم فعالی وجود ندارد.\nیک روم جدید بسازید.',
      'en': 'No active rooms.\nCreate a new one.',
    },
    'members': {'fa': '{n} عضو', 'en': '{n} members'},
    'createRoom': {'fa': 'ساخت روم جدید', 'en': 'New room'},
    'roomNameLabel': {'fa': 'نام روم', 'en': 'Room name'},
    'cancel': {'fa': 'انصراف', 'en': 'Cancel'},
    'create': {'fa': 'ساخت', 'en': 'Create'},
    'typeMessage': {'fa': 'پیام خود را بنویسید...', 'en': 'Type a message...'},
    'noMessages': {'fa': 'هنوز پیامی نیست.', 'en': 'No messages yet.'},
    'you': {'fa': 'شما', 'en': 'You'},
    'keyExchanging': {'fa': 'در حال تبادل کلید امن...', 'en': 'Exchanging secure keys...'},
    'keyReady': {'fa': 'کانال امن آماده است', 'en': 'Secure channel ready'},
    'keyFailed': {
      'fa': 'تبادل کلید انجام نشد. دوباره تلاش کنید.',
      'en': 'Key exchange timed out. Tap retry.',
    },
    'waitingKey': {'fa': 'در انتظار کلید...', 'en': 'Waiting for key...'},
    'cannotDecrypt': {'fa': 'رمزگشایی ممکن نیست', 'en': 'Cannot decrypt'},
    'encrypted': {'fa': 'رمزنگاری سرتاسری', 'en': 'End-to-end encrypted'},
    'roomClosed': {'fa': 'این روم بسته شد.', 'en': 'This room was closed.'},
    'keyReceiveFailed': {'fa': 'کلید روم دریافت نشد.', 'en': 'Could not receive the room key.'},
    'keyShareFailed': {'fa': 'ارسال کلید به عضو جدید انجام نشد.', 'en': 'Could not share the room key with the new member.'},
    'joiningRoom': {'fa': 'در حال ورود به روم...', 'en': 'Joining room...'},
    'joinTimeout': {'fa': 'سرور به ورود به روم پاسخ نداد.', 'en': 'The server did not answer the join request.'},
    'joinFailed': {'fa': 'ورود به روم انجام نشد.', 'en': 'Could not join the room.'},
    'notConnected': {'fa': 'اتصال به سرور قطع است.', 'en': 'Not connected to the server.'},
    'protocolMismatch': {
      'fa': 'سرور قدیمی روی این پورت در حال اجراست. آن را ببندید و برنامه را دوباره باز کنید.',
      'en': 'An old server is running on this port. Close it and restart the app.',
    },
    'reply': {'fa': 'پاسخ', 'en': 'Reply'},
    'copyText': {'fa': 'کپی متن', 'en': 'Copy text'},
    'replyingTo': {'fa': 'پاسخ به {name}', 'en': 'Replying to {name}'},
    'jumpToLatest': {'fa': 'رفتن به آخرین پیام', 'en': 'Jump to latest'},
    'sending': {'fa': 'در حال ارسال', 'en': 'Sending'},
    'sent': {'fa': 'ارسال شد', 'en': 'Sent'},
    'sendFailed': {'fa': 'ارسال نشد', 'en': 'Not sent'},
    'quotedMissing': {'fa': 'پیام اصلی در دسترس نیست', 'en': 'Original message not available'},
    'today': {'fa': 'امروز', 'en': 'Today'},
  };
}
