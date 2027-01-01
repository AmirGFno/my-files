# چت محلی (Flutter + WebSocket + E2EE)

یک اپ چت برای ویندوز و اندروید که به سرور WebSocket در شبکهٔ محلی (LAN) وصل می‌شود.
روم بسازید، وارد روم‌های فعال شوید و زنده گفتگو کنید. پیام‌ها **سرتاسری رمزنگاری** می‌شوند:
سرور هرگز متن پیام را نمی‌بیند.

> **هیچ داده‌ای ذخیره نمی‌شود.** روم‌ها و پیام‌های رمزشده فقط در RAM سرور هستند و با ری‌استارت پاک می‌شوند.
> کلید روم فقط در RAM اپ است و با خروج از روم یا حذف روم پاک می‌شود.
> روی دستگاه فقط **آدرس سرور، نام نمایشی، تم، زبان** و **کلید خصوصی دستگاه** (در حافظهٔ امن) ذخیره می‌شوند.

## ساختار پروژه

```
server/                      سرور Node.js (ws) + تست‌ها
  index.js
  test/chat.test.js
app/                         اپ Flutter (ویندوز و اندروید)
  lib/
    main.dart                نقطهٔ ورود و تعیین صفحهٔ اول
    app/app_controller.dart  وضعیت برنامه، اتصال، تم و زبان
    services/
      ws_service.dart        اتصال WebSocket
      crypto_service.dart    X25519 + HKDF + AES-256-GCM
      room_controller.dart   وضعیت روم، تبادل کلید و پیام‌های رمزشده
      local_host.dart        اجرای خودکار سرور در ویندوز
      settings_store.dart    ذخیرهٔ تنظیمات غیرحساس
    screens/                 تنظیمات، اتصال، روم‌ها، چت
    i18n/strings.dart        متن‌های فارسی و انگلیسی
    theme/palette.dart       تم هکری و تم تمیز
  assets/fonts/              JetBrains Mono (SIL OFL، آفلاین)
  scripts/generate_platforms.sh   ساخت پوشه‌های android/ و windows/
.github/workflows/build.yml  تست سرور، APK اندروید، بستهٔ ویندوز
```

---

## ۱. اجرای سرور

نیاز به Node.js نسخهٔ ۱۸ یا بالاتر دارد.

```bash
cd server
npm install
npm start          # پیش‌فرض: پورت 8080 روی 0.0.0.0
PORT=9000 npm start   # تغییر پورت
npm test           # تست‌های پروتکل
```

## ۲. نسخهٔ ویندوز: سرور داخلی

بستهٔ ویندوز (artifact با نام `windows-release`) شامل این‌هاست:

```
Release/
  local_chat.exe          اپ
  server/
    index.js              سرور
    package.json
    node_modules/         وابستگی‌ها (ws)
    node.exe              Node.js پرتابل؛ نیاز به نصب Node.js نیست
  ...                     DLL و فایل‌های Flutter
```

منطق اجرا:

1. اپ بررسی می‌کند پورت `8080` روی `127.0.0.1` باز است یا نه. اگر باز باشد، سرور از قبل در حال اجراست.
2. اگر باز نباشد و آدرس هاست به همین دستگاه اشاره کند، `server/node.exe index.js` را در پوشهٔ `server` اجرا می‌کند؛ بدون پنجرهٔ CMD.
3. تا ۱۰ ثانیه منتظر باز شدن پورت می‌ماند و بعد وصل می‌شود.
4. اگر `node.exe` همراه نباشد، از `node` سیستم استفاده می‌کند و در صورت نبود آن، پیام خطای واضح می‌دهد.

آدرس‌ها:

| کاربرد | آدرس |
|--------|------|
| خود همین دستگاه | `ws://127.0.0.1:8080` |
| سایر دستگاه‌های شبکه | `ws://<LAN-IP>:8080` (در صفحهٔ اتصال نمایش داده می‌شود و قابل کپی است) |

سرور بعد از بستن اپ هم تا ری‌استارت یا بستن `node.exe` از Task Manager در حال اجرا می‌ماند.

## ۳. پیدا کردن IP و فایروال ویندوز

- IP: در PowerShell دستور `ipconfig` را بزنید و **IPv4 Address** کارت شبکهٔ فعال (Wi-Fi یا Ethernet) را ببینید، مثلاً `192.168.1.50`. اپ همین آدرس را هم در صفحهٔ اتصال نشان می‌دهد.
- فایروال: Windows Defender Firewall → **Advanced settings** → **Inbound Rules** → **New Rule…** → **Port** → TCP → `8080` → **Allow the connection**.
- شبکه را **Private** انتخاب کنید؛ در شبکهٔ Public دستگاه‌های دیگر معمولاً دیده نمی‌شوند.
- اگر دستگاه‌ها هنوز وصل نمی‌شوند، هر دو دستگاه باید در یک Wi-Fi/LAN باشند و «AP isolation» روی روتر خاموش باشد.

## ۴. اندروید

اندروید می‌تواند هم میزبان باشد و هم به میزبان وصل شود. میزبانی با سرور داخلی (Dart) روی پورت `8080` و `0.0.0.0` انجام می‌شود، و سرویس پیش‌زمینه آن را زنده نگه می‌دارد.

- **Wi-Fi:** آدرس Wi-Fi دستگاه نمایش داده می‌شود.
- **فقط هات‌اسپات:** اگر Wi-Fi نباشد، آدرس هات‌اسپات (مثل `192.168.43.1`) نمایش داده می‌شود. آدرس هر ۵ ثانیه بازخوانی می‌شود، پس تغییر شبکه بدون باز کردن دوبارهٔ برنامه دیده می‌شود.
- دستگاه‌های دیگر آدرس `ws://<IP>:8080` را وارد می‌کنند.
- `AndroidManifest.xml` مجوز `INTERNET` و `usesCleartextTraffic="true"` را دارد تا `ws://` به IP محلی مجاز باشد.

## ۴٫۱ مهمان وب (بدون برنامه)

میزبان (ویندوز یا اندروید) همان پورت `8080` را برای صفحهٔ مرورگر هم باز می‌کند. دستگاهی که برنامه ندارد، آدرس `http://<IP>:8080` را در مرورگر باز می‌کند، نام می‌گذارد، و می‌تواند اتاق بسازد، فهرست اتاق‌ها را ببیند، وارد شود و گفتگو کند. رمزنگاری همان است که برنامه استفاده می‌کند (X25519، HKDF-SHA256، AES-256-GCM)، پس پیام‌ها برای کاربران برنامه خوانا هستند.

- مهمان وب **نمی‌تواند** مدیریت کند: حذف اتاق، تغییر نام یا تنظیمات، حذف عضو، و حذف پیام برای همه. سرور این فرمان‌ها را از هر اتصال مرورگری رد می‌کند (اتصال مرورگر هدر `Origin` دارد و برنامه ندارد). این یک محافظ برای مرورگر است، نه احراز هویت.
- صفحه کاملاً آفلاین است (بدون CDN)، چون دستگاه‌های هات‌اسپات اینترنت ندارند.
- صفحه با `node scripts/build-guest-page.js` (در پوشهٔ `server/`) ساخته می‌شود و هم در `server/web/guest.html` و هم در `app/lib/server/guest_page.dart` ذخیره می‌شود. تست‌ها اگر نسخه‌ها ناهمگون باشند شکست می‌خورند.
- `server/web/vendor.js` بسته‌ای از `@noble/curves`، `@noble/hashes` و `@noble/ciphers` (نسخه‌های 2.5.x) است که یک‌بار ساخته و در ریپو نگه داشته می‌شود.

## ۵. ساخت اپ (توسعه‌دهنده)



پیش‌نیاز: Flutter stable. برای اندروید JDK 17 و Android SDK، برای ویندوز Visual Studio 2022 با «Desktop development with C++».

```bash
cd app
flutter pub get
bash scripts/generate_platforms.sh          # android/ و windows/ را از قالب رسمی می‌سازد
flutter analyze
flutter run -d windows                       # یا -d <device> برای اندروید
flutter build apk --release
flutter build windows --release
```

> `flutter build apk --release` محلی بدون متغیرهای امضا، با کلید debug امضا می‌شود. APK‌ای که CI می‌سازد با keystore ثابت امضا می‌شود؛ بخش بعد را ببینید.

### امضای اندروید و آپدیت APK

اندروید فقط وقتی یک APK را روی نسخهٔ قبلی نصب می‌کند که **applicationId یکسان** و **همان کلید امضا** داشته باشد، و `versionCode` بزرگ‌تر. CI هر دو را تضمین می‌کند:

- **کلید ثابت:** CI با keystore‌ای امضا می‌کند که در GitHub Secrets است و داخل repository نیست.
- **versionCode:** برابر شماره run در GitHub Actions است (`--build-number=${{ github.run_number }}`)، پس هر بیلد از قبلی بالاتر است.
- **applicationId:** ثابت است و در `scripts/generate_platforms.sh` تنظیم می‌شود.

Secrets لازم (Settings → Secrets and variables → Actions → New repository secret):

| Secret | مقدار |
|--------|-------|
| `ANDROID_KEYSTORE_BASE64` | فایل keystore به صورت base64 |
| `ANDROID_KEYSTORE_PASSWORD` | رمز keystore |
| `ANDROID_KEY_ALIAS` | نام کلید داخل keystore |
| `ANDROID_KEY_PASSWORD` | رمز کلید |

ساخت keystore (یک بار، روی سیستم خودتان، با JDK):

```bash
keytool -genkeypair -v -keystore release.p12 -storetype PKCS12 \
  -alias localchat -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 release.p12 > release.p12.b64     # مقدار ANDROID_KEYSTORE_BASE64
```

در ویندوز (PowerShell): `[Convert]::ToBase64String([IO.File]::ReadAllBytes("release.p12"))`.

- **نسخهٔ پشتیبان بگیرید.** اگر keystore یا رمزها گم شوند، دیگر نمی‌توان آپدیت داد و کاربران باید حذف و نصب کنند. فایل keystore را هرگز commit نکنید.
- اگر Secrets تنظیم نشده باشند، job اندروید با پیام «Release signing secrets missing» متوقف می‌شود؛ عمداً به کلید debug برنمی‌گردد.
- **نکتهٔ انتقال:** APKهای قبلی با کلید دیگری امضا شده‌اند. روی اولین نسخه‌ای که با keystore جدید ساخته می‌شود **یک بار** باید اپ قبلی حذف و نصب شود. از آن به بعد آپدیت بدون حذف کار می‌کند.
- job اندروید در summary، گواهی امضا و `package` (شامل `versionCode`) را چاپ می‌کند تا بتوانید بررسی کنید.

## ۶. اجرای اول و تنظیمات

**اجرای اول:** فرم راه‌اندازی باز می‌شود. آدرس هاست (پیش‌فرض ویندوز `ws://127.0.0.1:8080`، اندروید `ws://192.168.1.104:8080`)، نام نمایشی، تم و زبان را انتخاب کنید و **اتصال و ذخیره** را بزنید. آدرس و نام فقط بعد از اتصال موفق ذخیره می‌شوند.

**اجراهای بعدی:** اپ بدون پرسیدن دوباره، با تنظیمات ذخیره‌شده وصل می‌شود. اگر اتصال نشد، پیام خطا همراه دکمه‌های **تلاش مجدد** و **ویرایش تنظیمات** نمایش داده می‌شود.

**صفحهٔ تنظیمات** (از صفحهٔ روم‌ها با آیکون چرخ‌دنده): آدرس هاست، نام نمایشی، تم و زبان. تغییر تم و زبان فوری اعمال و ذخیره می‌شود. تغییر آدرس یا نام، اتصال مجدد می‌سازد.

## ۷. تم‌ها و زبان

- **تم هکری:** پس‌زمینهٔ سیاه-سبز، لهجهٔ سبز نئونی با سایهٔ درخشان، فونت JetBrains Mono، شبکهٔ متحرک و خط‌های اسکن.
- **تم تمیز:** پس‌زمینهٔ روشن، آبی حرفه‌ای، کارت‌ها و سایه‌های ملایم.
- **زبان:** فارسی (RTL) و انگلیسی (LTR). انتخاب زبان با فرمت ساعت و جهت متن اعمال می‌شود.

## ۸. رمزنگاری سرتاسری (E2EE)

| بخش | روش |
|-----|------|
| کلید دستگاه | X25519. کلید خصوصی فقط در **حافظهٔ امن** (flutter_secure_storage) است و هرگز ارسال یا لاگ نمی‌شود. |
| کلید روم | ۳۲ بایت تصادفی AES-256-GCM که نفر اول روم می‌سازد. |
| انتقال کلید روم | عضو قدیمی‌تر کلید را با ECDH (X25519) + HKDF-SHA256 و AES-256-GCM برای عضو جدید wrap می‌کند. سرور پیام را فقط به `toId` می‌رساند. |
| پیام‌ها | AES-256-GCM با IV تصادفی ۱۲ بایتی. AAD شامل `roomId`، `senderId` و `timestamp` است. |
| سرور | فقط پاکت رمزشده (`iv`، `ciphertext`، `mac`) را نگه می‌دارد و پخش می‌کند. Plaintext پذیرفته نمی‌شود. |

جریان ورود عضو جدید:

1. عضو جدید `join_room` را همراه کلید عمومی خود می‌فرستد.
2. سرور لیست اعضا (با کلید عمومی) را به او می‌دهد و به بقیه `member_joined` می‌فرستد.
3. عضو قدیمی‌تر کلید روم را برای او wrap می‌کند و `wrapped_key` می‌فرستد.
4. عضو جدید کلید را باز می‌کند؛ پیام‌های قبلی رمزگشایی می‌شوند. تا آن زمان با «در انتظار کلید...» نشان داده می‌شوند.

**محدودیت‌ها (صادقانه):**

- کلیدهای عمومی از طریق سرور توزیع می‌شوند و **هنوز اعتبارسنجی خارج از باند** (مثل مقایسهٔ کد امنیتی بین دو دستگاه) ندارند. سرور مخرب می‌تواند کلید عمومی را عوض کند. برای شبکهٔ خانگی/دفتری قابل قبول است؛ برای امنیت بالاتر باید کد اثر انگشت اضافه شود.
- نام کاربر، زمان و اندازهٔ پیام به‌صورت متن ساده دیده می‌شوند؛ فقط محتوای پیام رمزنگاری می‌شود.
- اگر تنها عضو دارای کلید خارج شود، عضو بعدی کلید جدیدی نمی‌گیرد؛ در آن حالت باید از روم خارج و دوباره وارد شد.

## ۹. CI (GitHub Actions)

با push روی `main`:

| Job | کار | Artifact |
|-----|-----|----------|
| `server-test` | `npm ci` و `npm test` برای سرور | — |
| `dart-test` | `flutter analyze` (خروجی کامل در summary و artifact) و تست سرور Dart | `dart-analyze-log` |
| `android` | ساخت APK با keystore ثابت و `versionCode` = شماره run | `android-apk` |
| `windows` | ساخت ویندوز، کپی `server` با `node_modules`، `node.exe` پرتابل و تست دود آن | `windows-release` |

`android` و `windows` فقط بعد از موفقیت `server-test` اجرا می‌شوند.

## ۱۰. پروتکل WebSocket (JSON)

**کلاینت → سرور**

| type | فیلدها | توضیح |
|------|--------|-------|
| `join` | `name`, `publicKey` | ورود؛ `publicKey` کلید X25519 به‌صورت base64 (۳۲ بایت) |
| `list_rooms` | — | لیست روم‌ها |
| `create_room` | `name` | ساخت روم؛ پاسخ `room_created` (همراه `ownerToken` فقط برای سازنده) |
| `join_room` | `roomId`, `publicKey`, `ownerToken`? | ورود به روم؛ با `ownerToken` معتبر، مالکیت دوباره برقرار می‌شود. پاسخ `room_joined` |
| `leave_room` | `roomId` | خروج (روم حتی خالی شود باقی می‌ماند) |
| `delete_room` | `roomId`, `ownerToken` | فقط مالک؛ حذف روم، پیام‌ها و اعضا |
| `rename_room` | `roomId`, `ownerToken`, `newName` | فقط مالک؛ تغییر نام |
| `kick_member` | `roomId`, `ownerToken`, `targetClientId` | فقط مالک؛ اخراج عضو (مالک قابل اخراج نیست) |
| `message` | `roomId`, `id`, `iv`, `ciphertext`, `mac`, `timestamp` | پیام رمزشده |
| `wrapped_key` | `roomId`, `toId`, `iv`, `ciphertext`, `mac` | کلید روم wrap‌شده برای `toId` |

**سرور → کلاینت**

| type | فیلدها |
|------|--------|
| `welcome` | `clientId` |
| `rooms` | `rooms: [{id, name, memberCount, ownerId}]` (روم خالی هم با `memberCount: 0` دیده می‌شود) |
| `room_created` | `room: {id, name, memberCount, ownerId}`, `ownerToken` (فقط برای سازنده) |
| `room_joined` | `roomId`, `name`, `keyHolderId`, `isOwner`, `members: [{clientId, name, publicKey, isOwner}]`, `history` |
| `member_joined` | `roomId`, `member`, `keyHolderId` |
| `member_left` | `roomId`, `clientId` |
| `message` | `roomId`, `id`, `senderId`, `senderName`, `timestamp`, `iv`, `ciphertext`, `mac` |
| `wrapped_key` | `roomId`, `fromId`, `toId`, `iv`, `ciphertext`, `mac` |
| `room_deleted` | `roomId` (وقتی مالک روم را حذف کند) |
| `room_renamed` | `roomId`, `name` |
| `member_kicked` | `roomId`, `clientId` (به خود عضو اخراج‌شده و بقیه اعضا) |
| `error` | `message` |

محدودیت‌ها: نام کاربر ۳۲ کاراکتر، نام روم ۵۰ کاراکتر، ciphertext حداکثر ۴۰۹۶ کاراکتر base64، و ۱۰۰ پیام آخر هر روم در حافظه.

---

# English summary

**Local Chat** is a Flutter app (Windows and Android) that talks to a WebSocket host on the LAN. Messages are end-to-end encrypted: the server stores and relays only ciphertext, kept in RAM with a cap of 100 messages per room. Rooms are kept in RAM when they become empty; only the owner can delete a room (`delete_room`), rename it, or remove members. The owner token is given only to the creator and is kept in RAM by the app for the session.

- **Server** (`server/`): Node.js + `ws`. Run `npm install && npm start`, `npm test` runs the protocol tests.
- **Windows build**: the release folder contains `server/` with `node_modules` and a portable `node.exe`. The app starts the bundled server (hidden) when port 8080 is closed and it points to this machine. It shows the LAN address to share.
- **Android**: connects only; it never runs a host.
- **First run**: enter host, name, theme and language. They are saved after a successful connection. Later launches connect automatically; errors offer retry and edit.
- **Themes**: "hacker" (neon green, monospace, animated grid) and "clean" (light, blue). **Languages**: Persian (RTL) and English (LTR).
- **Crypto**: X25519 keys per device (private key in secure storage). The room key is a random AES-256-GCM key created by the first member and wrapped for each new member with X25519 + HKDF-SHA256 + AES-GCM. Messages are AES-256-GCM with AAD = roomId, senderId, timestamp.
- **Limits**: public keys are relayed by the server without out-of-band verification (no safety codes yet), and usernames and timestamps are visible to the server.
- **CI**: server tests, Android APK, and the Windows bundle with a smoke test of the bundled Node.js.
