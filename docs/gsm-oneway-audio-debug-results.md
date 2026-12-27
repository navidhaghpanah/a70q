# نتایج عیب‌یابی صدای یک‌طرفهٔ gsm2sip روی A70 — ران ۲۸ دسامبر

> این فایل نتایج اجرای `docs/gsm-oneway-audio-debug-runbook.md` است.
> همهٔ شناسه‌های شخصی (سریال، IP، شماره) حذف شده‌اند؛ مخزن عمومی است.
> هیچ mixer دستی تغییر نکرد و هیچ codec عوض نشد. نتیجهٔ شنیداری این ران در خروجی ثبت نشده است.

## نتیجهٔ اصلی (علت پیدا شد)

**Discovery ‏tinymix حین راه‌اندازی تماس timeout خورد (۳۰۰۰ میلی‌ثانیه) و mixer routing کل تماس skip شد.**

زنجیرهٔ اتفاق:

1. برنامه برای discovery، برای **هر مسیر موجود یک dump کامل mixer** اجرا می‌کند
   (`tinymix` بدون آرگومان، حدود ۳۵۰۰ کنترل). اندازه‌گیری idle: **یک dump حدود ۱٫۱۲ ثانیه**.
   دو مسیر موجود (‎`/data/local/tmp/tinymix` و `/system/bin/tinymix`) + کندی HAL صوتی حین تماس
   (خطاهای timeout در DSP) مجموع را از سقف ۳ ثانیه رد کرد.
2. لاگ قطعی در تماس:
   `RootShell: Resetting root shell — execForOutput timed out after 3000ms: [ -x '/data/local/tmp/tinymix' ] && ...`
   سپس `DeviceProfile: no runnable tinymix on device! ... root=unavailable`
   و `GsmCallManager: Audio bridge: speaker, mode=2, tinymix=NOT FOUND, profile=SM6150/SM7150 (WCD9375)`.
3. چون discovery fail شد، setup میکسر اجرا نشد:
   `RtpSession: Mixer: tinymix not found — cannot set incall_music mixer`
4. اسنپ‌شات mixer **حین تماس** تأیید می‌کند: همهٔ کنترل‌های مرتبط در تمام مدت تماس
   `Off` ماندند — دقیقاً مثل idle:
   - ‏`MultiMedia{1,4,8,9} Mixer VOC_REC_DL/UL` → ‏`Off Off`
   - ‏`Incall_Music/Incall_Music_2 Audio Mixer MultiMedia*` → ‏`Off Off`
   - ‏`Voc Rec Config` = ‏`1` (این از قبل درست بود)
5. Capture طرف مقابل عملاً سکوت بود (`rawCapRMS`):
   - ‏`VOICE_DOWNLINK`: ‏۲ و ۳ (نویز پس‌زمینه، نه صدا)
   - منابع fallback بعدی (`UNPROCESSED`، ‏`CAMCORDER`، ‏`VOICE_RECOGNITION`، ‏`MIC`، ‏`VOICE_COMMUNICATION`): **۰**
6. حدود ۱۰ ثانیه بعد، re-probe موفق شد (`tinymix found: /data/local/tmp/tinymix`) —
   ولی setup آن تماس از قبل skip شده بود و ردیابی نشد؛ کنترل‌ها همچنان Off خوانده شدند.
7. عامل تشدیدکننده: اپ حین تماس مکرراً `dumpsys media.audio_flinger` با بودجهٔ ۱۵۰۰ms اجرا کرد
   که روی A70 از ۱٫۵ ثانیه بیشتر طول کشید؛ هر بار RootShell reset شد (gen 1,3,5,...).
   در مقابل، `dumpsys` دستی ما با timeout ‏۱۰ ثانیه موفق بود (`exit=0`).
8. عوارض پایین‌دستی در لاگ: `playRMS=8` ثابت و بعداً `AudioTrack nonblocking write timed out`
   (den مسیر پخش incall_music باز نشده بود)؛ RTP در هر دو جهت جریان داشت ولی محتوای capture سکوت بود.

Diffهای ‏idle→in-call و in-call→after فقط تغییرات معمول روتینگ تماس صوتی سیستم
(TX SMIC/DEC، مسیر اسپیکر WSA و…) را نشان می‌دهند؛ هیچ تغییر gateway روی VOC_REC/Incall_Music نیست.

## خط زمانی کلیدی (از لاگ تماس)

| ساعت | اتفاق |
|---|---|
| 02:01:18 | استارت سرد اپ؛ ‏RootShell باز شد (discovery در استارت اجرا نمی‌شود) |
| ~02:02:27 | شروع setup تماس → discovery ‏tinymix |
| 02:02:30.838 | ‏timeout ‏۳۰۰۰ms discovery → reset شدن shell |
| 02:02:30.971 | ‏`Audio bridge: speaker, tinymix=NOT FOUND` |
| 02:02:32.501 | ‏skip شدن incall_music mixer |
| 02:02:40.062 | ‏re-probe موفق: ‏`tinymix found` (دیگر برای این تماس setup اجرا نشد) |
| 02:02:40 به بعد | همهٔ منابع capture ‏`rawCapRMS=0` |
| 02:03:08 به بعد | ‏timeout نوشتن AudioTrack؛ چرخهٔ reset ‏dumpsys ادامه دارد |

## قدم بعدی (تست تک‌مسیره — بدون تغییر دائمی)

هدف: در batch مربوط به discovery فقط **یک** dump کامل اجرا شود تا زیر ۳ ثانیه بماند.

1. زمان هر dump را جدا بگیر (`time` روی هر دو مسیر، idle).
2. کپی ‎`/data/local/tmp/tinymix` را موقتاً کنار بگذار
   (`mv` به ‎`.bak` — قابل برگشت) تا فقط `/system/bin/tinymix` در batch اجرا شود.
3. استارت سرد اپ + تماس واقعی با لاگ زنده (الگوی grep راهنما).
4. حین تماس به‌جای dump کامل، فقط کوئری تکی کنترل‌ها را بگیر:
   `MultiMedia9 Mixer VOC_REC_DL`، ‏`VOC_REC_UL`، ‏`MultiMedia1 ...`، ‏`Incall_Music Audio Mixer MultiMedia9`.
5. نتیجهٔ شنیداری هر دو طرف را یادداشت کن (معیار موفقیت راهنما).

اگر با یک مسیر هم discovery حین تماس از ۳ ثانیه گذشت، قدم بعد:
اسکریپت wrapper روی مسیر اول که در حالت بدون آرگومان به‌جای dump کامل
فقط یک کنترل تکی را query کند (و بقیهٔ فراخوانی‌ها را به باینری واقعی پاس بدهد) —
یا گزارش باگ به آپ‌استریم: ‏discovery نباید dump کامل اجرا کند / timeout ‏۳۰۰۰ms و
poll ‏۱٫۵۰۰ms مربوط به dumpsys روی این دستگاه خیلی کوتاه‌اند.

## وضعیت

علت یک‌طرفه بودن صدا مشخص و با لاگ اثبات شد؛ **هنوز رفع نشده** —
منتظر نتیجهٔ تست تک‌مسیره و تأیید شنیداری دوطرفه است.
