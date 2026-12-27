# راه‌اندازی Asterisk روی VPS برای تست SIP گوشی A70

> این سند راهنمای کامل و خودکفای نصب یک سرور Asterisk (PJSIP) روی VPS است.
> هرکسی که به VPS دسترسی SSH دارد می‌تواند از ابتدا تا انتها همین مراحل را اجرا کند.
> هدف: تست تماس SIP از گوشی Samsung A70 (با اپ Linphone) به یک سرور Asterisk خصوصی.

| مورد | مقدار |
|---|---|
| سرور | `<PUBLIC_IP>` (AWS Lightsail، us-east-2) |
| سیستم‌عامل سرور | Ubuntu |
| کاربر SSH | `ubuntu` (با sudo) |
| سرویس هدف | Asterisk 20 با درایور PJSIP روی UDP/5060 |
| کلاینت تست | گوشی A70 با Linphone + یک اکستنشن دوم برای تست تماس |

---

## ⚠️ قواعد سخت‌گیرانه (قبل از هر کاری بخوان)

1. **به سرویس‌های فعلی VPS دست نزن.** قبل از نصب هیچ تغییری، inventory بگیر و ذخیره کن (مرحلهٔ ۰).
2. **اگر Asterisk از قبل در حال اجراست، متوقف شو** و هیچ کانفیگی را overwrite نکن — به مالک اطلاع بده.
3. قبل از دست‌کاری `/etc/asterisk` حتماً بکاپ tar بگیر.
4. فایروال هاست (`ufw`) را فقط اگر از قبل فعال است اصلاح کن؛ **فعالش نکن** و به هیچ سرویس دیگری قانون اضافه/حذف نکن.
5. پسوردهای اکستنشن‌ها را روی خود سرور تولید کن، داخل فایل با مجوز `600` نگه دار، و فقط از کانال خصوصی به مالک تحویل بده. پسوردها را در چت عمومی، تیکت یا گیت نذار.
6. روی کنسول Lightsail هم باید پورت‌ها باز شوند (مرحلهٔ ۷) — این کار از داخل سرور ممکن نیست.

---

## مرحلهٔ ۰ — Inventory (فقط خواندنی، هیچ تغییری نیست)

```bash
{
  echo "--- $(date -u) ---"; hostname; grep -E "^(NAME|VERSION)=" /etc/os-release
  uptime; free -h; df -h /
  echo "--- running services ---"; systemctl list-units --type=service --state=running --no-legend
  echo "--- listening sockets ---"; sudo ss -lntup
  echo "--- docker ---"; command -v docker >/dev/null && sudo docker ps || echo "docker: not installed"
  echo "--- asterisk ---"; command -v asterisk >/dev/null && asterisk -V || echo "asterisk: not installed"
} | tee ~/pre-asterisk-inventory.txt

pgrep -x asterisk && echo "ASTERISK RUNNING: STOP and report to owner" || echo "asterisk not running: OK to proceed"
```

خروجی را نگه دار؛ در گزارش نهایی به مالک بگو چه سرویس‌هایی از قبل روی سرور در حال اجرا بوده‌اند.

## مرحلهٔ ۱ — نصب Asterisk

```bash
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -y
apt-cache policy asterisk | grep Candidate        # باید یک نسخه نشان بدهد
# اگر Candidate خالی بود (مخزن universe فعال نیست):
sudo add-apt-repository -y universe && sudo apt-get update -y

sudo apt-get install -y asterisk
asterisk -V                                          # نسخه را یادداشت کن
```

نصب پکیج Asterisk به‌تنهایی سرویس‌های دیگر را متوقف یا restart نمی‌کند.

## مرحلهٔ ۲ — بکاپ از کانفیگ قبلی (اگر وجود دارد)

```bash
sudo tar -czf ~/asterisk-config-backup-$(date +%Y%m%d_%H%M%S).tgz -C /etc asterisk 2>/dev/null || true
ls -lh ~/asterisk-config-backup-*.tgz
```

## مرحلهٔ ۳ — تولید پسورد اکستنشن‌ها و ذخیره در فایل امن

```bash
PHONE1_PASSWORD=$(openssl rand -hex 16)
PHONE2_PASSWORD=$(openssl rand -hex 16)
PUBLIC_IP=$(curl -fsS https://api.ipify.org)     # IP عمومی سرور؛ عمداً در این سند عمومی درج نشده است

( umask 077; cat > ~/sip-credentials.txt <<EOF
phone1_user=phone1
phone1_password=$PHONE1_PASSWORD
phone2_user=phone2
phone2_password=$PHONE2_PASSWORD
sip_domain=$PUBLIC_IP
sip_port=5060
EOF
)
chmod 600 ~/sip-credentials.txt
echo "PUBLIC_IP=$PUBLIC_IP"
```

> این پسوردها را در انتهای کار، خصوصی، به مالک تحویل بده.

## مرحلهٔ ۴ — نوشتن کانفیگ‌ها

### ۴.۱ — `/etc/asterisk/pjsip.conf`

```ini
[transport-udp]
type=transport
protocol=udp
bind=0.0.0.0:5060
external_signaling_address=<PUBLIC_IP>
external_signaling_port=5060
external_media_address=<PUBLIC_IP>

[phone1]
type=auth
auth_type=userpass
username=phone1
password=<PHONE1_PASSWORD>

[phone1]
type=aor
max_contacts=1
remove_existing=yes

[phone1]
type=endpoint
context=from-internal
disallow=all
allow=ulaw
allow=alaw
auth=phone1
aors=phone1
direct_media=no
rtcp_mux=yes

[phone2]
type=auth
auth_type=userpass
username=phone2
password=<PHONE2_PASSWORD>

[phone2]
type=aor
max_contacts=1
remove_existing=yes

[phone2]
type=endpoint
context=from-internal
disallow=all
allow=ulaw
allow=alaw
auth=phone2
aors=phone2
direct_media=no
rtcp_mux=yes
```

به‌جای `<PHONE1_PASSWORD>` و `<PHONE2_PASSWORD>` مقادیر مرحلهٔ ۳ را بگذار.

### ۴.۲ — `/etc/asterisk/extensions.conf`

```ini
[general]
static=yes
writeprotect=yes

[from-internal]
exten => 100,1,Answer()
exten => 100,n,Echo()
exten => 100,n,Hangup()

exten => 1001,1,Dial(PJSIP/phone1,30)
exten => 1001,n,Hangup()

exten => 1002,1,Dial(PJSIP/phone2,30)
exten => 1002,n,Hangup()
```

### ۴.۳ — `/etc/asterisk/rtp.conf`

```ini
[general]
rtpstart=10000
rtpend=20000
```

### ۴.۴ — خاموش‌کردن chan_sip (تا با PJSIP روی 5060 تداخل نکند)

```bash
grep -q "^noload => chan_sip.so" /etc/asterisk/modules.conf 2>/dev/null || \
  echo "noload => chan_sip.so" | sudo tee -a /etc/asterisk/modules.conf
sudo chmod 0640 /etc/asterisk/pjsip.conf /etc/asterisk/extensions.conf /etc/asterisk/rtp.conf
```

## مرحلهٔ ۵ — فایروال هاست (فقط اگر ufw فعال است)

```bash
sudo ufw status
# فقط اگر Status: active بود:
sudo ufw allow 5060/udp comment "Asterisk SIP"
sudo ufw allow 10000:20000/udp comment "Asterisk RTP"
```

اگر ufw فعال نیست، هیچ کاری نکن.

## مرحلهٔ ۶ — اجرا و وریفای روی سرور

```bash
sudo systemctl enable asterisk
sudo systemctl restart asterisk
sleep 3
sudo systemctl --no-pager status asterisk | head -20

asterisk -rx "core show version"
asterisk -rx "pjsip show endpoints"
asterisk -rx "pjsip show transports"
sudo ss -lnup | grep 5060
```

انتظار: نسخهٔ Asterisk چاپ شود، دو endpoint (`phone1`/`phone2`) بدون خطا لیست شوند، و یک سوکت UDP روی `0.0.0.0:5060` در حال listen باشد. اگر خطا دیدی:

```bash
sudo journalctl -u asterisk --no-pager -n 100
sudo tail -100 /var/log/asterisk/full 2>/dev/null || sudo tail -100 /var/log/asterisk/messages
```

## مرحلهٔ ۷ — فایروال ابری Lightsail (کار مالک، خارج از سرور)

در کنسول AWS Lightsail ← سرور ← تب **Networking → Firewall Rules** این دو قانون را اضافه کن:

| نوع | پروتکل | پورت |
|---|---|---|
| Custom | UDP | 5060 |
| Custom | UDP | 10000–20000 |

بدون این مرحله، از اینترنت گوشی REGISTER نمی‌تواند برسد — حتی اگر همه‌چیز روی سرور درست باشد.

## مرحلهٔ ۸ — تست با Linphone روی گوشی

در اپ Linphone گوشی یک SIP account بساز:

| فیلد | مقدار |
|---|---|
| Username | `phone1` |
| Password | مقدار `phone1_password` از `~/sip-credentials.txt` |
| Domain / Server | `<PUBLIC_IP>` |
| Port | `5060` |
| Transport | UDP |

انتظار: وضعیت اکانت **Registered** شود. بعد تست کن:

- شماره‌گیری `100` ← تست اکو (صدای خودت را می‌شنوی برگردد)
- یک کلاینت دوم با `phone2` (مثلاً Linphone روی کامپیوتر) بساز و از گوشی به `1002` زنگ بزن

روی سرور هم می‌توانی رجیستر شدن را ببینی:

```bash
asterisk -rx "pjsip show contacts"
```

## به‌روزرسانی Gateway (gsm2sip) — تغییرات لازم روی سرور

> این بخش وقتی لازم است که گوشی A70 نقش **GSM gateway** را بازی کند
> (پروژهٔ `pulpoff/gsm2sip` روی گوشی): تماس از اسپانیا ← Asterisk ← گوشی ← سیم‌کارت ← هر شماره‌ای.
> اگر Asterisk قبلاً طبق مراحل بالا نصب شده، فقط همین تغییرات دلتا را اعمال کن (اول بکاپ بگیر).

### ۱) `qualify_frequency` روی endpointها

در `pjsip.conf` به endpointهای `phone1` و `phone2` اضافه کن تا Asterisk با OPTIONS اتصال گوشی پشت NAT را زنده نگه دارد:

```ini
qualify_frequency=60
```

### ۲) کدک

یکی از این دو را انتخاب کن و در هر دو سمت یکی باشد:

- ساده‌ترین: گوشی gsm2sip روی **G.711 only**، سرور همان `ulaw/alaw` فعلی بماند؛ یا
- روی سرور به endpointها `allow=g722` اضافه شود و در gsm2sip پیش‌فرض G.722 بماند.

### ۳) Dialplan خروجی (اسپانیا ← سیم‌کارت ← هر شماره)

در `extensions.conf`، بخش `[from-internal]` (اکستنشن `phone2` اینجاست):

```ini
; مثال: در Linphone اسپانیا شماره‌گیری 9 + 98912xxxxxxx
exten => _9X.,1,NoOp(GSM gateway outbound)
exten => _9X.,n,Set(PJSIP_HEADER(add,INVITE,X-GSM-Forward)=+${EXTEN:1})
exten => _9X.,n,Dial(PJSIP/phone1,60)
exten => _9X.,n,Hangup()
```

در نسخه‌های جدید gsm2sip شماره از Request-URI هم خوانده می‌شود و `Dial(PJSIP/+<number>@phone1)`
کافی است؛ هر دو روش را روی سرور با تماس واقعی تست کن و همان که جواب داد نگه دار.

### ۴) Dialplan ورودی از سیم‌کارت (کسی به شمارهٔ گوشی زنگ می‌زند ← اسپانیا)

تماس ورودی GSM روی گوشی، از دید Asterisk یک تماس از endpoint `phone1` است. برای اینکه با تماس‌های عادی قاطی نشود:

1. در `pjsip.conf` مقدار `context` مربوط به endpoint `phone1` را از `from-internal` به **`from-gsm`** عوض کن.
2. در `extensions.conf` اضافه کن:

```ini
[from-gsm]
exten => _X.,1,Dial(PJSIP/phone2,30)
exten => _X.,n,Hangup()
```

### ۵) اعمال و وریفای

```bash
sudo tar -czf ~/asterisk-config-backup-$(date +%Y%m%d_%H%M%S).tgz -C /etc asterisk
asterisk -rx "pjsip reload" || sudo systemctl restart asterisk
asterisk -rx "dialplan show from-internal"
asterisk -rx "dialplan show from-gsm"
asterisk -rx "pjsip show endpoints"
```

تست نهایی (با گوشی آماده طبق `docs/a70-sip-setup.md`):

- از کلاینت اسپانیا (`phone2`): بگیر `9` + شمارهٔ مقصد ← موبایل مقصد زنگ بخورد، صدا دوطرفه.
- به شمارهٔ سیم‌کارت گوشی زنگ بزن ← تماس به `phone2` در اسپانیا برسد.

## عیب‌یابی سریع

| علامت | علت محتمل | کار |
|---|---|---|
| Linphone روی Registered نمی‌رود / timeout | فایروال ابری یا ufw بسته است | مرحلهٔ ۷ و ۵ را چک کن؛ با `tcpdump -i any port 5060` ببین پکت می‌رسد یا نه |
| خطای 401 Unauthorized | پسورد اشتباه | `~/sip-credentials.txt` را با مقدار داخل Linphone مقایسه کن |
| تماس وصل می‌شود ولی صدا یک‌طرفه/قطع است | RTP یا `external_media_address` | پورت‌های UDP ‏10000–20000 در فایروال ابری؛ IP داخل `external_media_address` باید IP عمومی سرور باشد |
| Asterisk استارت نمی‌شود | خطای کانفیگ یا پورت 5060 اشغال است | `journalctl -u asterisk`؛ با `sudo ss -lnup` ببین چه چیزی روی 5060 نشسته (chan_sip باید خاموش باشد — مرحلهٔ ۴.۴) |
| `Echo()` کار نمی‌کند | ماژول `app_echo` لود نشده | `asterisk -rx "module load app_echo.so"` و در `modules.conf` بررسی کن |

## Rollback (برگرداندن سرور به حالت قبل)

```bash
sudo systemctl stop asterisk
sudo systemctl disable asterisk   # اگر قبلاً سرویس نصب نبود، اختیاری
# برگرداندن کانفیگ قبلی (مسیر فایل بکاپ مرحلهٔ ۲):
sudo tar -xzf ~/asterisk-config-backup-<timestamp>.tgz -C /etc
# حذف قانون‌های ufw (فقط اگر در مرحلهٔ ۵ اضافه‌شده‌اند):
sudo ufw delete allow 5060/udp
sudo ufw delete allow 10000:20000/udp
```

## گزارش تحویل به مالک

این موارد را به مالک گزارش بده:

1. خروجی inventory مرحلهٔ ۰ (چه سرویس‌هایی از قبل فعال بودند)
2. نسخهٔ Asterisk نصب‌شده
3. خروجی `pjsip show endpoints` و `ss -lnup | grep 5060`
4. پسوردهای `phone1`/`phone2` (فقط از کانال خصوصی) و مسیر فایل `~/sip-credentials.txt`
5. تأیید اینکه فایروال ابری Lightsail (مرحلهٔ ۷) توسط مالک باز شده و تست Linphone (Registered + تماس تستی) انجام شده است

---

*پس‌زمینه: کرنل گوشی (Galaxy A70، LineageOS 22.2) helperهای SIP کانترک/NAT کرنل را built-in دارد؛ این سرور فقط قسمت userspace/PBX را تأمین می‌کند. برای تماس از داخل شبکهٔ خانگی هم می‌شود به‌جای IP عمومی از IP داخلی سرور استفاده کرد، بدون هیچ تغییری در کانفیگ سمت سرور به‌جز domain.*

*مراحل سمت گوشی (Linphone، تست تماس و چک‌لیست نهایی): `docs/a70-sip-setup.md`*
