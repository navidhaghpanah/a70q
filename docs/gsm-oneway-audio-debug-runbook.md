# راهنمای عیب‌یابی صدای یک‌طرفهٔ gsm2sip روی A70

**هدف:** پیدا کردن علت اینکه در تماس واقعی GSM، صدا از A32 به طرف مقابل می‌رسد
ولی صدای طرف مقابل (سیم‌کارت A70) به A32 نمی‌رسد.  
**پیش‌نیاز:** گزارش جلسه در `docs/session-report-2026-12-27.md` را اول بخوان.

## وضعیت فعلی (خلاصه)

| مورد | وضعیت |
|---|---|
| Asterisk روی VPS، اکستنشن‌های `phone1`/`phone2` | ✅ فعال و رجیستر شده |
| تماس Echo ‏`100` از A32 | ✅ صدای دوطرفه سالم |
| gsm2sip روی A70، هر ۸ چک `check-device.sh` | ✅ پاس شده (پروفایل SM6150/WCD9375) |
| تماس واقعی GSM (A32 ← Asterisk ← سیم A70) | ⚠️ وصل می‌شود، RTP دوطرفه هست |
| صدای A32 → طرف تماس | ✅ می‌رسد |
| صدای طرف تماس → A32 | ❌ نمی‌رسد (مشکل اصلی) |
| لاگ برنامه حین تماس قبلی | ⚠️ ‏`tinymix=NOT FOUND` و `Mixer: tinymix NOT FOUND` |

## نکتهٔ کلیدی از کد gsm2sip (مهم برای تست)

برنامه برای پیدا کردن tinymix فقط وجود فایل را چک نمی‌کند؛ از داخل root shell
**خود باینری را اجرا می‌کند** و فقط اگر اجرا موفق باشد آن را «پیدا شده» حساب می‌کند:

- مسیرهای چک‌شده به‌ترتیب: `/data/local/tmp/tinymix` ← `/vendor/bin/tinymix` ← `/system/bin/tinymix` ← `/system/xbin/tinymix`
- اگر پیدا نشود، هر ۵ ثانیه دوباره تلاش می‌کند (کش فقط برای موفقیت ثبت می‌شود)
- نتیجهٔ «NOT FOUND» در لاگ یعنی در آن لحظه، اجرای باینری از shell برنامه fail شده
  (timeout روت، context‏ SELinux، ABI نامطابق، یا مردن shell) — نه لزوماً نبودن فایل

پس تست‌های زیر دقیقاً همان چیزی را امتحان می‌کنند که برنامه امتحان می‌کند.

## قوانین ایمنی (قبل از شروع)

1. اول فقط کارهای **فقط‌خواندنی** (لاگ، ls، tinymix بدون آرگومان، dumpsys) انجام می‌شود.
2. هیچ مقدار mixer را دستی عوض نکن تا مقدار قبلی‌اش ثبت شده باشد.
3. SELinux را دائمی permissive نکن؛ اگر برای تشخیص موقت لازم شد، بلافاصله برگردان:
   `adb shell su -c "setenforce 1"`
4. نیازی به نصب مجدد Asterisk یا پاک‌کردن کانفیگ‌ها نیست.

## آماده‌سازی

- A70 با USB به کامپیوتر وصل، شارژر متصل، در حالت بیدار؛ `adb root` موفق (uid=0)
- A32 با اکانت `phone2` رجیستر شده و آمادهٔ تماس
- یک طرف تماس ثابت/موبایل برای صحبت‌کردن در تماس واقعی
- زمان شروع/پایان هر تست را یادداشت کن (برای هم‌گام‌کردن لاگ‌ها)

## مرحلهٔ ۰ — بررسی سریع قبل از تماس

```bash
adb devices
adb shell su -c id
adb shell getprop ro.board.platform
adb shell getprop ro.product.cpu.abi
adb shell su -c "ls -lZ /data/local/tmp/tinymix /system/bin/tinymix /vendor/bin/tinymix 2>&1"
adb shell su -c "ls -l /data/adb/modules/sip-gsm-gateway/ 2>&1 | head -20"
```

## مرحلهٔ ۱ — تست Discovery دقیقاً مثل برنامه

```bash
# برای هر مسیر: آیا فایل اجرایی هست و خود باینری هم بدون خطا اجرا می‌شود؟
adb shell su -c '[ -x /data/local/tmp/tinymix ] && /data/local/tmp/tinymix >/dev/null 2>&1; echo "local_tmp exit=$?"'
adb shell su -c '[ -x /system/bin/tinymix ] && /system/bin/tinymix >/dev/null 2>&1; echo "system_bin exit=$?"'
adb shell su -c '[ -x /vendor/bin/tinymix ] && /vendor/bin/tinymix >/dev/null 2>&1; echo "vendor_bin exit=$?"'
adb shell su -c 'command -v tinymix; which tinymix; echo "which exit=$?"'

# خطای SELinux حین اجرا؟
adb shell su -c "dmesg | grep -i avc | grep -i tinymix | tail -20"
adb logcat -d 2>/dev/null | grep -i -E "avc.*denied|tinymix" | tail -30
```

تفسیر: `exit=0` یعنی آن مسیر سالم است. غیرصفر یعنی همان‌جا مشکل است
(permission/context گواه ۱۲۶/۱۲۷ معمولاً ABI یا execute نشدن است).

## مرحلهٔ ۲ — شروع لاگ‌برداری

در یک ترمینال جدا شروع کن و تا پایان تست باز نگه دار:

```bash
adb logcat -c
adb logcat -v time | grep -E "tinymix|RootShell|Mixer|AudioRecord|VOC|Incall|GsmCall|RtpSession|DeviceProfile|callagent"
```

زمان دقیق برقراری تماس و قطع آن را یادداشت کن تا بعداً در لاگ پیداش کنی.

## مرحلهٔ ۳ — Snapshot ‏mixer در حالت Idle (قبل از تماس)

```bash
adb shell su -c "/data/local/tmp/tinymix" > /tmp/a70-mixer-idle.txt 2>&1
grep -n -i -E "VOC_REC|Incall_Music|Voc Rec" /tmp/a70-mixer-idle.txt
```

اگر مسیر بالا نبود، همان دستور را با `/system/bin/tinymix` امتحان کن و مسیر استفاده‌شده را یادداشت کن.

## مرحلهٔ ۴ — تماس تستی کنترل‌شده

1. اول از A32 تماس Echo ‏`100` بگیر (۳۰ ثانیه) — مطمئن شو مسیر SIP سالم است.
2. بعد تماس واقعی GSM را از A32 بگیر: `9` + شمارهٔ مقصد (یا URI کامل SIP طبق گزارش).
3. وقتی طرف تماس جواب داد:
   - طرف مقابل ۱۰ ثانیه پیوسته صحبت کند،
   - ۵ ثانیه سکوت،
   - ۱۰ ثانیه صحبت،
   - سپس تماس را قطع کن.
4. در تمام مدت، روی A70 هیچ دکمه‌ای نزن؛ فقط لاگ را ببین.

## مرحلهٔ ۵ — جمع‌آوری حین تماس (داخل ۳۰ ثانیهٔ تماس)

در یک ترمینال دیگر اجرا کن:

```bash
# Snapshot mixer حین تماس
adb shell su -c "/data/local/tmp/tinymix" > /tmp/a70-mixer-incall.txt 2>&1
grep -n -i -E "VOC_REC|Incall_Music|Voc Rec" /tmp/a70-mixer-incall.txt

# مسیر capture در AudioFlinger (با timeout، چون قبلاً timeout داده)
timeout 10 adb shell su -c "dumpsys media.audio_flinger" > /tmp/a70-audioflinger-incall.txt 2>&1; echo "dumpsys exit=$?"

# خلاصهٔ لاگ همان لحظه
adb logcat -d 2>/dev/null | grep -E "tinymix|RootShell|AudioRecord|VOC_REC|rawCapRMS" | tail -60
```

به مقادیر `rawCapRMS` موقع صحبت و سکوت طرف مقابل توجه ویژه کن:
اگر موقع صحبت بالا نمی‌رود، capture دارد سکوت می‌گیرد، نه صدای واقعی.

## مرحلهٔ ۶ — بعد از تماس و مقایسه

```bash
adb shell su -c "/data/local/tmp/tinymix" > /tmp/a70-mixer-after.txt 2>&1
diff /tmp/a70-mixer-idle.txt /tmp/a70-mixer-incall.txt
diff /tmp/a70-mixer-incall.txt /tmp/a70-mixer-after.txt
```

## درخت تصمیم (نتیجه ← اقدام بعدی)

| مشاهده | نتیجه‌گیری | قدم بعدی |
|---|---|---|
| tinymix در مرحلهٔ ۱ هم fail می‌شود | مشکل context/اجرا/ABI فایل روی سیستم | اصلاح context یا کپی باینری arm64 درست در مسیر درست؛ بررسی AVC |
| مرحلهٔ ۱ سالم است ولی حین تماس برنامه باز هم «NOT FOUND» می‌زند | مشکل RootShell برنامه (timeout یا shell مرده) | لاگ RootShell حین تماس را نگه دار و به پروژه گزارش کن |
| tinymix پیدا شد ولی mixer setup خطا داد یا `VOC_REC_DL` اشتباه route شد | پروفایل SM6150 برای A70 دقیق نیست (frontend فرق دارد) | مقایسه با snapshot دستگاه مرجع Poco X3 NFC؛ گزارش به پروژه برای DeviceProfile |
| RMS موقع صحبت بالا می‌رود ولی A32 چیزی نمی‌شنود | مشکل پایین‌دست (RTP/codec) است، نه mixer | بررسی `RtpSession` و مذاکرهٔ کدک روی سرور |
| همه‌چیز درست route شد و RMS هم بالا رفت | تست شنیداری نهایی | تأیید دوطرفه با گوش کاربر و طرف تماس |

## بررسی جداگانهٔ Codec (غیر از مشکل اصلی)

در تست قبلی، preferences گوشی `g711` ذخیره شده بود ولی تماس واقعی با `g722` مذاکره شد.
این اختلاف را جداگانه بررسی کن:

```bash
# روی VPS — ببین هر leg با چه کدکی مذاکره شده
asterisk -rx "pjsip show channelstats"
```

تا وقتی علت صدای یک‌طرفه پیدا نشده، codec را دست نزن.

## قالب گزارش برگشت (پر شده برگردان)

```text
تاریخ/ساعت تست:
نتیجه exit هر مسیر tinymix (مرحله ۱):
SELinux AVC خطای tinymix داشت؟ بله/خیر — متن خطا:
در لاگ حین تماس tinymix پیدا شد؟ بله/خیر
Mixer setup خطایی داد؟ متن خطا:
rawCapRMS موقع صحبت طرف مقابل:
rawCapRMS موقع سکوت:
Voc Rec Config حین تماس:
diff مهم mixer (idle در برابر in-call):
صدای A32 ← طرف مقابل رسید؟ بله/خیر
نتیجهٔ شنیداری نهایی:
```

## معیار موفقیت نهایی

موفقیت فقط وقتی اعلام می‌شود که **هر دو طرف** صدای هم را بشنوند:
کاربر از A32 صدای طرف تماس را بشنود **و** طرف تماس صدای کاربر را بشنود.
RTP دوطرفه یا `loss=0%` به‌تنهایی کافی نیست.
