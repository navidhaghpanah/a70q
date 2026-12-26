# Kali NetHunter Kernel for Samsung Galaxy A70

**هستهٔ کالی نتهانتر برای سامسونگ گلکسی A70 — مدل SM-A705FN / کدنیم a70q**

این مخزن نسخهٔ A70 پروژهٔ NetHunter است که از کار انجام‌شده روی A32 منتقل شده است. هدف، ساخت کرنل و بستهٔ AnyKernel3 برای همان دستگاه است؛ فایل‌های مخصوص A32/MTK مستقیماً روی این درخت اعمال نمی‌شوند.

> **وضعیت:** یک بیلد کامل آزمایشی با Android Clang/LLD 14.0.6 موفق شد؛ `Image.gz-dtb`، DTB/DTBOها و ۱۴۲ ماژول ساخته و ZIP آزمایشی بسته‌بندی شد. فلش و اجرای installer روی دستگاه، انتخاب DTBO برای firmware و AVB هنوز تست نشده‌اند. خروجی را فقط روی مدل، رام و تصویر بوت سازگار تست کنید.

## مشخصات هدف

| مورد | مقدار |
|---|---|
| دستگاه | Samsung Galaxy A70, SM-A705FN / a70q |
| SoC | Qualcomm SM6150 (Snapdragon 675) |
| معماری | arm64 |
| کرنل پایه | Linux 4.14.190 |
| رام هدف سورس | LineageOS 20 / Android 13 |
| defconfig | `a70q_nethunter_v8_defconfig` |
| تصویر کرنل | `Image.gz-dtb` (DTB متصل به تصویر) |
| پارتیشن بوت مورد انتظار | `/dev/block/by-name/boot`، غیر A/B؛ باید روی firmware خودتان بررسی شود |

سورس مرجع:
[`Thullalong69/android_kernel_samsung_a70q`](https://github.com/Thullalong69/android_kernel_samsung_a70q)،
شاخهٔ `nethunter-v8.2` و commit پین‌شدهٔ `ae245ee0a9705e0c0733ed3abd0c54bab2d972b0`.

## چه چیزی از A32 منتقل شده است؟

- اسکریپت دریافت سورس، نصب تولچین، کانفیگ، کامپایل و بسته‌بندی.
- workflow دستی GitHub Actions برای ساخت ZIP.
- اعتبارسنجی سخت‌گیرانه برای جلوگیری از بیلد سورس اشتباه یا حذف شدن درایورهای NetHunter.
- بستهٔ AnyKernel3 با `split_boot` قبل از `flash_boot` و متغیرهای uppercase فعلی AK3.
- اگر بیلد `.ko` تولید کند، ماژول‌ها با حفظ پوشهٔ `<kernel-release>/` و `modules.dep` بسته‌بندی می‌شوند و helper module در صورت تغییر کرنل خود را حذف می‌کند. نصب helper فقط وقتی انجام می‌شود که یک module store از قبل از Magisk/KernelSU موجود باشد؛ این پکیج manager یا KernelSU را نصب نمی‌کند.

### تفاوت‌های مهم با A32

1. **پچ‌های A32/MTK کپی نشده‌اند.** سورس A70 خودش تغییرات NetHunter، درایورهای بی‌سیم و کانفیگ مخصوص خود را دارد.
2. **خروجی `Image.gz-dtb` است.** نام فایل نباید به `Image.gz` تغییر داده شود، چون DTB متصل از دست می‌رود.
3. **KernelSU-Next به‌صورت پیش‌فرض فعال نیست.** درخت مرجع A70 شامل integration اختصاصی A32 نیست؛ این پروژه ادعای روت یا KernelSU ندارد.
4. درایورهای اصلی Wi-Fi/BT در defconfig مرجع بیشتر به‌صورت built-in هستند؛ ماژول‌های اختیاری فقط در صورت وجود بسته می‌شوند.

## بیلد محلی

نیازمند Ubuntu/Debian، GCC برای ابزارهای host، `bc`/`cpio`/`kmod` و اتصال به GitHub است. مسیر پیش‌فرض از Android Clang/LLD برای arm64 استفاده می‌کند و cross-GCC لازم ندارد. روی host از قبل آماده می‌توان با `SKIP_APT=1 bash scripts/setup_environment.sh` نصب apt را رد کرد:

```bash
git clone https://github.com/navidhaghpanah/a70q.git
cd a70q

# dependencies + Android Clang/LLD 14.0.6 (r450784d)
bash scripts/setup_environment.sh

# دریافت سورس مرجع با commit پین‌شده
bash scripts/fetch_kernel.sh

# verify + config + Image.gz-dtb/dtbs/modules + ZIP
bash scripts/build.sh
```

خروجی در مسیر زیر ساخته می‌شود:

```text
releases/NetHunter-Kernel-A705FN-YYYYMMDD_HHMM.zip
```

اگر سورس را از قبل دارید:

```bash
KERNEL_DIR=/path/to/android_kernel_samsung_a70q bash scripts/build.sh
```

برای دنبال‌کردن آخرین commit شاخه به‌جای commit پین‌شده:

```bash
KERNEL_COMMIT='' bash scripts/fetch_kernel.sh
```

`JOBS` را هم می‌توانید تغییر دهید؛ مقدار پیش‌فرض ۴ است تا مصرف حافظه کنترل شود. بیلدهای بعدی از `.config` موجود استفاده می‌کنند؛ برای بازنشانی کامل بعد از تغییر سورس یا compiler، `RECONFIGURE=1 bash scripts/build.sh` اجرا کنید. اگر host شما هدرهای OpenSSL را نصب نکرده اما نسخهٔ سازگار آن‌ها و `libcrypto` را دارد، می‌توانید مسیرها را با `HOST_OPENSSL_INCLUDE` و `HOST_CRYPTO_LIB` به `scripts/build.sh` بدهید.

## GitHub Actions

به بخش **Actions** بروید، workflow **Build Kali NetHunter Kernel for Galaxy A70** را انتخاب و **Run workflow** بزنید. در پایان artifact با نام `NetHunter-Kernel-A705FN` آماده می‌شود.

ورودی‌ها برای تست سورس جایگزین هم در دسترس‌اند؛ تغییر `defconfig_name` یا سورس به معنی تست‌نشده بودن نتیجه است.

## قبل از فلش — لطفاً بخوانید

- فقط برای **SM-A705FN / a70q** و رام/boot image سازگار استفاده کنید. A70های دیگر و A32 با این ZIP سازگار فرض نمی‌شوند.
- قبل از تست، از پارتیشن‌های `boot` و `dtbo` (و در صورت نیاز `vbmeta`) بکاپ کامل بگیرید و راه بازگشت داشته باشید.
- در ریکاوری بررسی کنید:
  ```bash
  getprop ro.product.device
  getprop ro.build.version.release
  uname -r
  ```
- defconfig مرجع برای LineageOS 20 / Android 13 است؛ پشتیبانی از One UI یا سایر ورژن‌های اندروید تضمین نشده است.
- `Image.gz-dtb` شامل DTB است. انتخاب DTBO/DTBO revision باید با firmware دستگاه یکی باشد؛ یک DTB تصادفی جایگزین نکنید.
- سورس A70 در هدف `dtbs` چندین overlay یورویی (`r00` تا `r14` با برخی شماره‌های حذف‌شده) می‌سازد؛ انتخاب مجموعه و ترتیب آن‌ها باید با firmware یکی باشد. ZIP فعلی `dtbo.img` را نمی‌نویسد و پارتیشن `dtbo` را دست نمی‌زند. اگر firmware شما به DTBO جدید نیاز دارد، باید تصویر سازگار و **امضاشده با AVB** جداگانه آماده و فلش شود؛ خروجی خام `mkdtimg` برای فلش مستقیم کافی نیست.
- فلش موفق کامپایل به معنی سازگاری سخت‌افزاری یا تست روی گوشی نیست. اگر bootloop یا خطای boot image دیدید، ZIP را فلش نکنید و لاگ را بررسی کنید.

## ساختار

```text
.github-workflow-fix/build-kernel.yml.fixed  # workflow برای کپی دستی
anykernel3/anykernel.sh             # تنظیمات فلش مخصوص A70
scripts/fetch_kernel.sh             # دریافت سورس مرجع
scripts/setup_environment.sh        # وابستگی‌ها و تولچین
scripts/verify_kernel.sh            # بررسی سورس و درایورها
scripts/configure_kernel.sh         # ساخت .config واقعی
scripts/build.sh                    # کامپایل و پکیج
scripts/package_anykernel.sh        # ساخت ZIP و اعتبارسنجی آن
```

## Credits و مجوز

- کرنل و پچ‌های NetHunter: [Thullalong69/android_kernel_samsung_a70q](https://github.com/Thullalong69/android_kernel_samsung_a70q) و پایهٔ [rtd1250/android_kernel_samsung_sm6150](https://github.com/rtd1250/android_kernel_samsung_sm6150).
- قالب فلش: [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) و مجوزش در ZIP حفظ می‌شود.
- تولچین: Android Clang 14.0.6 r450784d و LLD از mirror عمومی `kolak-devs/clang-r450784d`؛ نسخهٔ اصلی AOSP است. mirror قبلی Droidian به‌دلیل نبودن فایل کامل `clang-14` در اینجا استفاده نمی‌شود.

کد کرنل تحت مجوزهای منابع اصلی (عمدتاً GPLv2) است. استفاده از ابزارهای تست امنیتی فقط برای محیط‌ها و دستگاه‌های مجاز است.
