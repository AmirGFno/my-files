# اپ چت محلی (Flutter + WebSocket)

یک اپ چت ساده برای ویندوز و اندروید که به یک سرور WebSocket در شبکه محلی (LAN) وصل می‌شود.
کاربران می‌توانند روم بسازند، وارد روم‌های فعال شوند و به‌صورت زنده گفتگو کنند.

> **هیچ داده‌ای ذخیره نمی‌شود.** روم‌ها و پیام‌ها فقط در حافظهٔ RAM سرور نگه‌داری می‌شوند
> و با ری‌استارت سرور پاک می‌شوند. اپ کلاینت هم فقط آدرس هاست و نام نمایشی را ذخیره می‌کند.

## ساختار پروژه

```
server/                 سرور Node.js (ws)
  index.js
  test/chat.test.js
app/                    اپ Flutter (ویندوز و اندروید)
  lib/
    main.dart
    screens/            connect_screen, rooms_screen, chat_screen
    services/ws_service.dart
    models/chat_message.dart
  scripts/generate_platforms.sh   ساخت پوشه‌های android/ و windows/
.github/workflows/build.yml       ساخت خودکار APK و نسخهٔ ویندوز
```

## ۱. اجرای سرور (Host)

سرور را روی کامپیوتری اجرا کنید که بقیهٔ دستگاه‌ها به آن دسترسی شبکهٔ محلی دارند.
نیاز به Node.js نسخهٔ ۱۸ یا بالاتر دارد.

```bash
cd server
npm install
npm start
```

به‌طور پیش‌فرض روی پورت `8080` و همهٔ آدرس‌های شبکه (`0.0.0.0`) گوش می‌دهد.
برای تغییر پورت:

```bash
# Linux / macOS
PORT=9000 npm start

# Windows (PowerShell)
$env:PORT=9000; npm start
```

تست‌های سرور:

```bash
npm test
```

## ۲. پیدا کردن IP کامپیوتر هاست

- **ویندوز:** در PowerShell یا Command Prompt دستور `ipconfig` را بزنید و آدرس **IPv4 Address**
  کارت شبکهٔ فعال (Wi-Fi یا Ethernet) را یادداشت کنید، مثلاً `192.168.1.50`.
- **macOS / Linux:** دستور `ip addr` یا `ifconfig` را اجرا کنید.

آدرس اتصال کلاینت به این شکل است:

```
ws://192.168.1.50:8080
```

## ۳. باز کردن پورت در فایروال ویندوز

اگر کلاینت‌ها نمی‌توانند وصل شوند، فایروال ویندوز احتمالاً ورودی روی پورت را بسته است.

1. Windows Defender Firewall → **Advanced settings** → **Inbound Rules** → **New Rule…**
2. نوع قانون: **Port** → TCP → پورت `8080` (یا پورتی که انتخاب کرده‌اید)
3. اجازهٔ اتصال (**Allow the connection**) را انتخاب کنید و نام قانون را مثلاً `Local Chat` بگذارید.

همچنین مطمئن شوید شبکهٔ فعلی به‌عنوان **Private** تنظیم شده باشد؛ در شبکهٔ Public معمولاً
دستگاه‌های دیگر دیده نمی‌شوند.

## ۴. ساخت و اجرای اپ Flutter

### پیش‌نیازها

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (کانال stable)
- برای اندروید: Android Studio یا Android SDK و JDK 17
- برای ویندوز: Visual Studio 2022 با workload «Desktop development with C++»

### آماده‌سازی

پوشه‌های `android/` و `windows/` توسط ابزار Flutter ساخته می‌شوند (و کد اپ به آن‌ها تزریق می‌شود).
این کار را یک‌بار انجام دهید:

```bash
cd app
flutter pub get
bash scripts/generate_platforms.sh          # هر دو پلتفرم
# یا فقط: bash scripts/generate_platforms.sh android
```

این اسکریپت در `AndroidManifest.xml` موارد زیر را اضافه می‌کند:
- مجوز `INTERNET` (لازم برای نسخهٔ Release)
- `android:usesCleartextTraffic="true"` تا اتصال `ws://` به IP محلی مجاز باشد.

### اجرای در حالت توسعه

```bash
flutter run -d windows     # ویندوز
flutter run -d <device>    # اندروید (گوشی یا امولاتور)
```

### ساخت نسخهٔ Release

```bash
# اندروید: فایل APK در app/build/app/outputs/flutter-apk/app-release.apk
flutter build apk --release

# ویندوز: پوشهٔ app/build/windows/x64/runner/Release
flutter build windows --release
```

> نکته: APK ساخته‌شده با کلید debug امضا می‌شود. برای انتشار واقعی، signing config اختصاصی تعریف کنید.

### اتصال از اپ

1. اپ را باز کنید و آدرس هاست (مثلاً `ws://192.168.1.50:8080`) و نام نمایشی را وارد کنید.
2. دکمهٔ **اتصال** را بزنید. در صورت خطا، آدرس را اصلاح کرده و دوباره تلاش کنید.
3. در صفحهٔ روم‌ها می‌توانید روم جدید بسازید یا روی یک روم کلیک کنید.
4. با دکمهٔ بازگشت از روم خارج شوید؛ روم خالی شده با آخرین خروج حذف می‌شود.

## ۵. GitHub Actions

با هر push به شاخهٔ `main` فایل `.github/workflows/build.yml` اجرا می‌شود:

| Job | سیستم‌عامل | خروجی (Artifact) |
|-----|-----------|------------------|
| `android` | ubuntu-latest | `android-apk` (فایل `app-release.apk`) |
| `windows` | windows-latest | `windows-release` (پوشهٔ Release) |

هر دو job از `subosito/flutter-action@v2` با کانال `stable` استفاده می‌کنند.

## پروتکل WebSocket

همهٔ پیام‌ها JSON هستند.

**کلاینت → سرور**

| type | فیلدها | توضیح |
|------|--------|-------|
| `join` | `name` | ورود اولیه؛ سرور `welcome` می‌فرستد |
| `list_rooms` | — | درخواست لیست روم‌ها |
| `create_room` | `name` | ساخت روم (پاسخ: `room_created`) |
| `join_room` | `roomId` | ورود به روم (پاسخ: `room_joined` با تاریخچه) |
| `leave_room` | `roomId` | خروج از روم |
| `message` | `roomId`, `text` | ارسال پیام |

**سرور → کلاینت**

| type | فیلدها |
|------|--------|
| `welcome` | `clientId` |
| `rooms` | `rooms: [{id, name, memberCount}]` |
| `room_created` | `room: {id, name}` |
| `room_joined` | `roomId`, `name`, `history` |
| `message` | `roomId`, `id`, `senderId`, `senderName`, `text`, `timestamp` |
| `room_deleted` | `roomId` (وقتی آخرین عضو خارج شود) |
| `error` | `message` |

محدودیت‌ها: نام کاربر تا ۳۲ کاراکتر، نام روم تا ۵۰ کاراکتر، متن پیام تا ۱۰۰۰ کاراکتر،
و حداکثر ۱۰۰ پیام آخر برای هر روم در حافظه.
