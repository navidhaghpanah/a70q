# گزارش کار A70 / VPS / A32 — پروژه SIP و GSM Gateway

تاریخ جلسه: 2026-12-27

> این فایل نسخهٔ پاک‌سازی‌شدهٔ گزارش جلسه است. IP عمومی سرور، سریال‌های ADB و
> شمارهٔ تست با placeholder جایگزین شده‌اند چون مخزن عمومی است.
> هیچ رمز عبوری در این گزارش درج نشده است.

## ۱) هدف پروژه

تماس از Linphone گوشی دوم (`phone2`) به Asterisk روی VPS و سپس به سیم‌کارت A70
از طریق gsm2sip؛ مسیر برگشت تماس سیم‌کارت به `phone2` نیز تنظیم شد.

## ۲) مخزن و ساخت کرنل

- مخزن: https://github.com/navidhaghpanah/a70q
- فایل `.github/workflows/sip-kernel.yml` از طریق رابط وب روی `main` نصب شد
  (کامیت نصب اولیه: `f1afa08af90dbb80c4f4f24dbe60c198bfffaaeb`).
- اجرای اولیه SIP/los20:
  https://github.com/navidhaghpanah/a70q/actions/runs/52086741798 — موفق.
- پس از تأیید مرج PR #4، نسخهٔ جدید workflow با ورودی `kernel_profile` نصب شد
  (کامیت به‌روزرسانی: `9fe249b7778e72784f66cf25242318e0efff3918`).
- اجرای los22.2 / تگ `sip-kernel-a70q-los22.2`:
  https://github.com/navidhaghpanah/a70q/actions/runs/52108818737

## ۳) VPS

- IP عمومی: `<PUBLIC_IP>`
- SSH: کاربر `ubuntu` — نام محلی اتصال: `<ssh-alias>`
- سیستم‌عامل مشاهده‌شده: Ubuntu 26.04.1 LTS
- Asterisk نصب‌شده: `22.5.2~dfsg+~cs6.15.60671435-1`
  (نسخهٔ موجود مخزن Ubuntu، نه Asterisk 20 مندرج در راهنمای اولیه)
- پیش از نصب، Asterisk وجود نداشت و UDP/5060 آزاد بود.
- Inventory قبل از نصب: `/home/ubuntu/pre-asterisk-inventory.txt`
- سرویس‌های قبلی شامل OpenVPN، PasarGuard، Docker و containerd بودند؛ پس از تغییرات نیز active مشاهده شدند.
- کانتینر node از pasarguard/node:v0.5.7 در حال اجرا بود.

اقدامات انجام‌شده روی VPS:

- نصب Asterisk از مخزن Ubuntu و فعال‌کردن سرویس برای شروع خودکار.
- رفع خطای تشخیص package در اسکریپت نصب (ترکیب `pipefail` و `grep -q` باعث تشخیص اشتباه نبودن Candidate شده بود).
- بررسی/اعمال فعال‌بودن مخزن universe.
- ساخت دو endpoint احراز هویت‌شده `phone1` و `phone2` با رمزهای تصادفی.
- ذخیرهٔ رمزها در `/home/ubuntu/sip-credentials.txt` با مجوز 600.
- PJSIP روی UDP/5060 با `external_signaling_address` و `external_media_address` برابر IP عمومی سرور.
- RTP روی UDP ‏10000–20000.
- غیرفعال‌کردن `chan_sip`.
- `direct_media=no`، `rtcp_mux=yes`.
- تنظیمات NAT: ‏`rtp_symmetric=yes`، ‏`force_rport=yes`، ‏`rewrite_contact=yes`.
- کدک‌های `ulaw`/`alaw` و سپس `g722` فعال شدند.
- ‏`qualify_frequency=60` روی AORهای `phone1`/`phone2` اعمال شد (این گزینه متعلق به AOR است، نه endpoint).
- ‏ufw روی میزبان نصب/فعال نبود؛ فعال نشد و قانون میزبان اضافه نشد.
- هیچ تغییر فایروال ابری از کنسول/API در آن جلسه تأیید نشد.

شواهد شبکه:

- درخواست OPTIONS از اینترنت پاسخ `SIP/2.0 401 Unauthorized` گرفت (دسترسی عمومی SIP برقرار است).
- بسته‌های UDP آزمایشی روی پورت‌های 10000، 15000 و 20000 به VPS رسیدند
  (این سه تست به‌تنهایی بررسی تک‌تک پورت‌های بازهٔ RTP یا قوانین کامل فایروال ابری نیست).

بکاپ‌ها و لاگ‌ها:

- `/home/ubuntu/asterisk-config-backup-20261227_220729.tgz`
- `/home/ubuntu/asterisk-pre-gateway-1798398261.tgz`
- `/home/ubuntu/asterisk-gateway-activate-<timestamp>.tgz`
- `/home/ubuntu/asterisk-install.log`

Dialplan:

- `100` → ‏Answer / Echo / Hangup
- `1001` → ‏`PJSIP/phone1`
- `1002` → ‏`PJSIP/phone2`
- در `from-internal`: الگوی `_9X.` پیش‌شمارهٔ 9 را حذف و
  ‏`Dial(PJSIP/+${EXTEN:1}@phone1,60)` اجرا می‌کند.
- ‏`phone1` پس از نصب gateway به context برابر `from-gsm` منتقل شد.
- در `from-gsm`: الگوی `_X.` و مقصد `s` به `PJSIP/phone2` هدایت می‌شوند.

## ۴) A70

- مدل: `SM-A705FN / a70q` — سریال ADB: `<A70_SERIAL>`
- Android 15 — LineageOS: `22.2-20260607-UNOFFICIAL-a70q`
- کرنل مشاهده‌شده: `4.14.190-perf+ #1 SMP PREEMPT Sun Dec 27 12:40:49 UTC 2026 aarch64`
- ‏`CONFIG_NF_CONNTRACK_SIP=y` و `CONFIG_NF_NAT_SIP=y`
- هیچ قانون CT helper اضافی برای این سناریو اعمال نشد.

مرحلهٔ تست SIP معمولی:

- نصب Linphone از F-Droid، حساب `phone1` روی UDP/5060.
- مجوز میکروفون و اعلان و استثنای بهینه‌سازی باتری اعمال شد.
- وضعیت Connected در برنامه و Contact در Asterisk مشاهده شد.
- تماس `100` وصل شد؛ سرور Echo و RTP دوطرفه با `loss=0%` نشان داد.
- تماس ورودی هنگام خاموش‌بودن صفحه به حالت Ringing رسید.
- این تست‌ها به‌تنهایی سلامت صدای سیم‌کارت را ثابت نمی‌کنند.

مرحلهٔ GSM gateway:

- Magisk: 31.1 (31100)
- پروژه: https://github.com/pulpoff/gsm2sip — ریلیز v1.4.20، فایل `gateway-magisk.zip`
- SHA-256 تأییدشده با digest ریلیز:
  `277861dd1a85433c71a310d0ecb808c36d302b6bfe165ef52237a56137c740f6`
- Module ID: `sip-gsm-gateway` — App package: `com.callagent.gateway`
- ماژول از داخل Magisk نصب و دستگاه reboot شد؛ برنامه به‌عنوان default phone app انتخاب شد.
- Rooted debugging در Developer options فعال شد؛ `adb root` موفق بود (uid=0).
- سیاست root ماژول برای UID برنامه allow داشت.
- مجوزهای CAPTURE_AUDIO_OUTPUT، RECORD_AUDIO، CALL_PHONE و ANSWER_PHONE_CALLS تأیید شدند.

حساب gateway:

- server=`<PUBLIC_IP>`، port=`5060`، user=`phone1`
- codec ذخیره‌شده در preferences: ‏`g711`
- ‏`autoconnect=true`، ‏`use_stun=true`
- ‏`own_number=1002` به‌عنوان مقصد مسیریابی SIP (شمارهٔ واقعی سیم‌کارت نیست)
- Linphone روی A70 غیرفعال شد تا با gateway روی همان اکانت تداخل نکند.
- Gateway روی سرور به‌صورت Contact فعال / Avail مشاهده شد.

بررسی `check-device.sh` رسمی پروژه: هر ۸ بررسی گذشت (telephony hardware،
incall_music_uplink در audio policy، پشتیبانی incall_music در HAL، usecaseهای ضبط حین تماس،
voice_extn/vsid/call_state، Incall_Music mixer، ‏VOC_REC_DL/VOC_REC_UL، ‏Voc Rec Config).
نتیجهٔ ابزار: «Fully supported on paper» — این نتیجه تست واقعی صوت و سازگاری کامل profile A70 نیست.
Profile انتخاب‌شده در برنامه: SM6150/SM7150 (WCD9375).

## ۵) گوشی دوم A32

- مدل: `SM-A325F / a32` — سریال ADB: `<A32_SERIAL>` — Android 13
- Linphone از قبل نصب بود؛ APK آن با `install -r` به‌روز شد.
- حساب `phone2` روی سرور `<PUBLIC_IP>:5060` با UDP تنظیم شد.
- مجوز میکروفون/اعلان و whitelist باتری اعمال شد.
- ‏`phone1` و `phone2` هم‌زمان روی Asterisk وضعیت Avail داشتند.
- تماس echo ‏`100` از A32 وصل شد (~۶۸ ثانیه، ulaw، RTP دوطرفه، `loss=0%`).

## ۶) تست واقعی GSM

- شمارهٔ تست تأییدشده توسط کاربر: `<TEST_NUMBER>` — فرم بین‌المللی: ‏`+<TEST_NUMBER>`
- Dial از A32 به‌صورت URI کامل SIP انجام شد (اولین 9 پیش‌شمارهٔ gateway است؛
  هنگام ورود شمارهٔ خام در Linphone، normalization نمایش مقصد را تغییر می‌داد).
- سرور تماس را به `PJSIP/+<TEST_NUMBER>@phone1` فرستاد؛ ابتدا Ringing و سپس هر دو leg در حالت Up.
- در نمونهٔ ثبت‌شده: leg گوشی با `g722` و leg ‏phone2 با `ulaw` مذاکره شدند؛
  هر دو جهت RTP packet داشتند و `loss=0%` گزارش شد.
- با وجود ذخیرهٔ `g711` در preferences، در تماس واقعی leg gateway با `g722` مذاکره شد؛
  علت این اختلاف هنوز بررسی نشده است.
- تماس در پایان بسته شد و کانال فعالی باقی نماند.

نتیجهٔ واقعی طبق گزارش کاربر:

- صدای کاربر از A32 به طرف تلفن ثابت می‌رسید.
- صدای طرف تلفن ثابت به A32 نمی‌رسید.
- بنابراین مسیر SIM/A70 → SIP/A32 مشکل دارد.
- وجود packet دوطرفهٔ RTP به معنی محتوای صوتی درست در هر دو جهت نیست.

## ۷) عیب‌یابی صدای یک‌طرفه

شواهد مهم از logcat تماس قبلی:

- ‏`AUDIO: tinymix=NOT FOUND`
- ‏`Mixer: tinymix NOT FOUND — cannot set controls`
- ‏`profile=SM6150/SM7150 (WCD9375)`
- ‏`AudioRecord: VOICE_DOWNLINK@16k` با موفقیت باز شده بود.
- مقادیر `rawCapRMS` حدود 82، 66، 35 و 24 دیده شد (به‌تنهایی صدای قابل‌فهم را ثابت نمی‌کند).
- ‏RootShell ‏timeoutهای `dumpsys media.audio_flinger` را ثبت کرده بود.

بررسی‌های انجام‌شده:

- `tinymix` در `/data/local/tmp/tinymix` و `/system/bin/tinymix` وجود داشته و قابل اجرا بوده است.
- دسترسی مستقیم root به mixerها موفق بود؛ کنترل‌های `VOC_REC_DL/UL` و `Incall_Music` موجود بودند.
- اجرای tinymix از UID برنامه بدون su طبیعتاً permission denied می‌داد؛
  اجرای `su` تو‌در‌تو از UID برنامه به root و سپس tinymix موفق شد (exit=0).
- SELinux در حالت Enforcing ماند.
- gateway force-stop و دوباره اجرا شد تا shell root از نو ساخته شود.
- پیش از تست، snapshot mixer idle در `/data/local/tmp/a70-mixer-idle.txt` ذخیره شد.
- هیچ تغییر دستی mixer یا build/patch سفارشی برنامه در این مرحله اعمال نشد.

نتیجهٔ تست دوم طبق گزارش کاربر: تماس دوباره وصل شد ولی مشکل دقیقاً همان بود (صدای یک‌طرفه).
در تست دوم شواهد زندهٔ mixer/capture جمع‌آوری نشد؛ نمی‌توان گفت tinymix در تست دوم پیدا شد یا خیر.
Restart gateway مشکل را حل نکرد. علت نهایی هنوز قطعی نیست.

فرضیهٔ کاری (تأییدنشده): داخل برنامه، کشف tinymix توسط RootShell شکست خورده
(با اینکه باینری روی سیستم هست و اجرای دستی با su موفق است)، در نتیجه mixer setup
حین تماس اعمال نشده و مسیر `VOC_REC_DL`/`VOICE_DOWNLINK` صدای واقعی طرف مقابل را نمی‌گیرد.

## ۸) وضعیت نهایی و گام‌های بعدی

Setup پایهٔ SIP، نصب ماژول، register و راه‌اندازی تماس GSM انجام شده است.
صدای برگشتی SIM/A70 → A32 هنوز حل نشده است.
ادعای «gateway با صدای دوطرفه کار می‌کند» تأیید نشده است.

گام بعدی هنگام برگشت کاربر:

1. A70 با USB و ADB root وصل بماند؛ A32 برای تماس `phone2` آماده باشد.
2. قبل و حین یک تماس واقعی، لاگ تازهٔ DeviceProfile / RootShell / GsmCallManager / RtpSession جمع شود.
3. موفقیت واقعی کشف tinymix و اجرای mixer setup در همان تماس بررسی شود؛
   به پیام بازشدن RootShell به‌تنهایی اکتفا نشود.
4. snapshot mixer قبل/حین/بعد و AudioFlinger capture route / PCM بررسی شود.
5. مسیر `VOICE_DOWNLINK` و `VOC_REC_DL`، مقدار `Voc Rec Config` و frontend واقعی A70 با profile مرجع مقایسه شود.
6. اختلاف codec ذخیره‌شدهٔ `g711` با مذاکرهٔ `g722` بررسی شود.
7. هر تغییر mixer/profile با ثبت مقدار قبلی و امکان rollback انجام شود.
8. نتیجه فقط بعد از تأیید شنیداری دوطرفهٔ کاربر و طرف تماس موفق اعلام شود.

اطلاعات محرمانه: رمزهای `phone1`/`phone2` در `/home/ubuntu/sip-credentials.txt`
روی VPS و فایل خصوصی credentials روی گوشی نگهداری می‌شوند و در این گزارش کپی نشده‌اند.
برای ادامه، نصب مجدد Asterisk یا پاک‌کردن کانفیگ‌ها لازم نیست.
