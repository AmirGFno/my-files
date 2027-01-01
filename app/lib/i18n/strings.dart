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
    'themeBluePink': {'fa': 'آبی و صورتی', 'en': 'Blue & Pink'},
    'themeMono': {'fa': 'سیاه و سفید', 'en': 'Black & white'},
    'themeNormalDark': {'fa': 'تیره', 'en': 'Dark'},
    'confirmSendFileTitle': {'fa': 'ارسال فایل', 'en': 'Send file'},
    'confirmSendFileBody': {
      'fa': '«{name}» ({size}) رمزنگاری سرتاسری و ارسال می‌شود. ادامه می‌دهید؟',
      'en': '"{name}" ({size}) will be sent end-to-end encrypted. Continue?',
    },
    'confirmSend': {'fa': 'ارسال', 'en': 'Send'},
    'portBusyForeign': {
      'fa': 'پورت {port} توسط برنامه دیگری اشغال است. برنامه از پورت‌های بعدی استفاده می‌کند.',
      'en': 'Port {port} is used by another program. The app will use the next free port.',
    },
    'noFreePort': {
      'fa': 'هیچ‌کدام از پورت‌های {ports} آزاد نیست. برنامه‌های اضافی را ببندید.',
      'en': 'None of the ports {ports} is free. Close other programs and try again.',
    },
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
    'hostOnPhone': {
      'fa': 'این گوشی را میزبان گفتگو کن',
      'en': 'Host the chat on this phone',
    },
    'hostOnPhoneHint': {
      'fa': 'دستگاه‌های دیگر در همان Wi-Fi با آدرس زیر وصل می‌شوند.',
      'en': 'Other devices on the same Wi-Fi connect to the address below.',
    },
    'hostRunning': {
      'fa': 'در حال اجرا · پورت {port}',
      'en': 'Running · port {port}',
    },
    'hostStopped': {
      'fa': 'خاموش',
      'en': 'Off',
    },
    'hostNoWifi': {
      'fa': 'آدرس Wi-Fi پیدا نشد. به یک شبکه Wi-Fi وصل شوید.',
      'en': 'No Wi-Fi address found. Connect to a Wi-Fi network.',
    },
    'hostAlreadyRunning': {
      'fa': 'یک میزبان دیگر از این برنامه در حال اجراست.',
      'en': 'Another host from this app is already running.',
    },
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
    'historyPromptBody': {
      'fa': 'تاریخچه چت‌های قبلی را می‌خواهید ببینید؟',
      'en': 'Do you want to see the earlier chat history?',
    },
    'historyYes': {'fa': 'بله', 'en': 'Yes'},
    'historyNo': {'fa': 'خیر', 'en': 'No'},
    'requestHistory': {'fa': 'درخواست تاریخچه', 'en': 'Request history'},
    'clearLocalHistory': {'fa': 'پاک کردن تاریخچه محلی', 'en': 'Clear local history'},
    'clearLocalHistoryConfirm': {
      'fa': 'تاریخچه این روم فقط از همین دستگاه پاک می‌شود. کلید روم می‌ماند و چیزی به سرور یا اعضا ارسال نمی‌شود.',
      'en': 'This room\'s history is removed from this device only. The room key stays, and nothing is sent to the server or members.',
    },
    'historyCleared': {'fa': 'تاریخچه محلی پاک شد.', 'en': 'Local history cleared.'},
    'historyUnavailable': {
      'fa': 'هیچ عضو آنلاین دیگری برای ارسال تاریخچه نیست.',
      'en': 'No other member is online to send the history.',
    },
    'historyNoResponse': {
      'fa': 'عضو پاسخ‌دهنده جواب نداد. دوباره تلاش کنید.',
      'en': 'The member did not respond. Try again.',
    },
    'historySynced': {'fa': 'تاریخچه دریافت و ذخیره شد.', 'en': 'History received and saved.'},
    'historyIncomplete': {'fa': 'بخشی از تاریخچه دریافت نشد.', 'en': 'Part of the history was not received.'},
    'needOldKey': {
      'fa': 'برای رمزگشایی این پیام به کلید قدیمی روم نیاز است.',
      'en': 'This message needs an older room key to decrypt.',
    },
    'requestKeyAgain': {'fa': 'درخواست کلید مجدد', 'en': 'Request key again'},
    'keyNoOneOnline': {
      'fa': 'هیچ عضو دیگری برای ارسال کلید آنلاین نیست.',
      'en': 'No other member is online to send the key.',
    },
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
    'fileTooLarge': {'fa': 'حجم فایل بیشتر از ۱۰ مگابایت است.', 'en': 'The file is larger than 10 MB.'},
    'fileEmpty': {'fa': 'فایل خالی است.', 'en': 'The file is empty.'},
    'fileReadFailed': {'fa': 'خواندن فایل انجام نشد.', 'en': 'Could not read the file.'},
    'attachFile': {'fa': 'انتخاب فایل (حداکثر ۱۰ مگابایت)', 'en': 'Attach a file (max 10 MB)'},
    'menuMore': {'fa': 'گزینه‌ها', 'en': 'More'},
    'menuOpen': {'fa': 'ورود به روم', 'en': 'Open room'},
    'menuRoomInfo': {'fa': 'اطلاعات و اعضا', 'en': 'Room info and members'},
    'sendingFile': {'fa': 'در حال رمزنگاری و ارسال فایل...', 'en': 'Encrypting and sending the file...'},
    'saveFile': {'fa': 'ذخیره فایل', 'en': 'Save file'},
    'fileSaved': {'fa': 'فایل ذخیره شد.', 'en': 'File saved.'},
    'fileSaveFailed': {'fa': 'ذخیره فایل انجام نشد.', 'en': 'Could not save the file.'},
    'previewFile': {'fa': 'پیش‌نمایش', 'en': 'Preview'},
    'copyFileName': {'fa': 'کپی نام فایل', 'en': 'Copy file name'},
    'hideHere': {'fa': 'حذف از نمای من', 'en': 'Hide on my device'},
    'details': {'fa': 'جزئیات پیام', 'en': 'Message details'},
    'detailSender': {'fa': 'فرستنده', 'en': 'Sender'},
    'detailTime': {'fa': 'زمان', 'en': 'Time'},
    'detailSize': {'fa': 'حجم', 'en': 'Size'},
    'detailType': {'fa': 'نوع', 'en': 'Type'},
    'detailEncryption': {'fa': 'رمزنگاری', 'en': 'Encryption'},
    'encryptionValue': {'fa': 'AES-256-GCM سرتاسری', 'en': 'AES-256-GCM end-to-end'},
    'close': {'fa': 'بستن', 'en': 'Close'},
    'previewUnavailable': {
      'fa': 'پیش‌نمایش این نوع فایل در اپ وجود ندارد. می‌توانید فایل را ذخیره و با برنامه دلخواه باز کنید.',
      'en': 'No preview for this file type. Save it and open it with an app of your choice.',
    },
    'fileCardHint': {'fa': 'برای ذخیره، نگه دارید یا راست‌کلیک کنید', 'en': 'Hold or right-click for options'},
    'appearance': {'fa': 'ظاهر', 'en': 'Appearance'},
    'chatBackgroundLabel': {'fa': 'پس‌زمینه چت', 'en': 'Chat background'},
    'chatSettings': {'fa': 'تنظیمات چت', 'en': 'Chat settings'},
    'saveFilesLocally': {'fa': 'ذخیره فایل‌ها روی این دستگاه', 'en': 'Save files on this device'},
    'winMinimize': {'fa': 'کوچک کردن', 'en': 'Minimize'},
    'winMaximize': {'fa': 'بزرگ کردن', 'en': 'Maximize'},
    'winRestore': {'fa': 'بازگردانی', 'en': 'Restore'},
    'winClose': {'fa': 'بستن', 'en': 'Close'},
    'deletedModeMenu': {'fa': 'نمایش پیام‌های حذف‌شده', 'en': 'Deleted messages'},
    'deletedModeTitle': {'fa': 'پیام‌های حذف‌شده در این روم', 'en': 'Deleted messages in this room'},
    'deletedModeHint': {
      'fa': 'فقط مالک روم این را تعیین می‌کند و برای همه اعضا یکسان اعمال می‌شود.',
      'en': 'Only the room owner sets this. It applies to everyone in the room.',
    },
    'deletedPlaceholder': {'fa': 'نشان دادن جای پیام', 'en': 'Show a placeholder'},
    'deletedRemove': {'fa': 'حذف کامل از چت', 'en': 'Remove completely'},
    'messageDeleted': {'fa': 'این پیام حذف شد', 'en': 'This message was deleted'},
    'fileNotSaved': {'fa': 'فایل روی این دستگاه ذخیره نشده است', 'en': 'File not saved on this device'},
    'deleteForMe': {'fa': 'حذف برای من', 'en': 'Delete for me'},
    'deleteForEveryone': {'fa': 'حذف برای همه', 'en': 'Delete for everyone'},
    'deleteForEveryoneConfirm': {'fa': 'این پیام برای همه حذف شود؟', 'en': 'Delete this message for everyone?'},
    'roomMissingRestore': {
      'fa': 'چت {name} در سرور در دسترس نیست. آیا می‌خواهید آن را بازیابی کنید؟',
      'en': 'Chat {name} is not available on the server. Do you want to restore it?',
    },
    'restoreRoom': {'fa': 'بازیابی', 'en': 'Restore'},
    'notOnServer': {'fa': 'روی سرور نیست', 'en': 'Not on the server'},
    'fileCancelled': {'fa': 'انتقال فایل لغو شد', 'en': 'File transfer cancelled'},
    'fileTransferring': {'fa': 'در حال انتقال فایل', 'en': 'Transferring file'},
    'deleteFromDeviceConfirm': {
      'fa': 'همه داده‌های این چت از این دستگاه پاک شود؟ (پیام‌ها، کلید و تاریخچه)',
      'en': 'Delete all data of this chat from this device? (messages, key and history)',
    },
    'deleteFromDevice': {'fa': 'حذف از این دستگاه', 'en': 'Delete from this device'},
    'roomRestored': {'fa': 'چت بازیابی شد', 'en': 'Chat restored'},
    'restoreFailed': {'fa': 'بازیابی انجام نشد', 'en': 'Restore failed'},
    'fontLabel': {'fa': 'فونت برنامه', 'en': 'App font'},
    'fontAuto': {'fa': 'خودکار (بر اساس تم و زبان)', 'en': 'Automatic (theme and language)'},
    'fontVazirmatn': {'fa': 'وزیرمتن (فارسی)', 'en': 'Vazirmatn (Persian)'},
    'fontInter': {'fa': 'Inter (انگلیسی)', 'en': 'Inter (English)'},
    'fontJetBrains': {'fa': 'JetBrains Mono (هکری)', 'en': 'JetBrains Mono (hacker)'},
    'bg_matrix': {'fa': 'باران ماتریکس', 'en': 'Matrix rain'},
    'bg_scanline': {'fa': 'اسکن‌لاین و گرید', 'en': 'Scanline grid'},
    'bg_circuit': {'fa': 'مدار الکترونیکی', 'en': 'Circuit'},
    'bg_particles': {'fa': 'ذرات متحرک', 'en': 'Floating particles'},
    'bg_dots': {'fa': 'نقطه‌چین', 'en': 'Dots'},
    'bg_grid': {'fa': 'شطرنجی ملایم', 'en': 'Soft grid'},
    'bg_gradient': {'fa': 'گرادیان نرم', 'en': 'Soft gradient'},
    'bg_shapes': {'fa': 'اشکال محو', 'en': 'Faded shapes'},
    'bg_paper': {'fa': 'بافت کاغذی', 'en': 'Paper texture'},
    'bg_plain': {'fa': 'ساده', 'en': 'Plain'},
    'ownerBadge': {'fa': 'مالک', 'en': 'Owner'},
    'leaveRoomTitle': {'fa': 'روم حذف شود یا باز بماند؟', 'en': 'Delete the room or keep it open?'},
    'leaveRoomBody': {
      'fa': 'شما مالک این روم هستید. با حذف روم، پیام‌ها و اعضا برای همه از بین می‌روند. اگر باز بماند، روم خالی در سرور می‌ماند تا خودتان حذفش کنید یا سرور ری‌استارت شود.',
      'en': 'You own this room. Deleting it removes its messages and members for everyone. If you keep it, the empty room stays on the server until you delete it or the server restarts.',
    },
    'deleteAndLeave': {'fa': 'خروج و حذف روم', 'en': 'Leave and delete room'},
    'leaveKeep': {'fa': 'خروج بدون حذف', 'en': 'Leave without deleting'},
    'membersTitle': {'fa': 'اعضای روم', 'en': 'Room members'},
    'renameRoom': {'fa': 'تغییر نام', 'en': 'Rename'},
    'deleteRoom': {'fa': 'حذف روم', 'en': 'Delete room'},
    'deleteRoomConfirm': {
      'fa': 'روم برای همه حذف شود؟ پیام‌ها و اعضا از بین می‌روند.',
      'en': 'Delete the room for everyone? Messages and members will be removed.',
    },
    'kickMember': {'fa': 'اخراج', 'en': 'Remove'},
    'kickConfirm': {'fa': 'این عضو از روم اخراج شود؟', 'en': 'Remove this member from the room?'},
    'youWereRemoved': {'fa': 'مالک روم شما را از روم خارج کرد.', 'en': 'The room owner removed you from this room.'},
    'save': {'fa': 'ذخیره', 'en': 'Save'},
    'newRoomName': {'fa': 'نام جدید روم', 'en': 'New room name'},
  };
}
