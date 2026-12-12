# نقشهٔ ساختار و رفتار CK.VPN

این سند نقشهٔ کلی پروژه است: فایل‌ها کجا هستند، سرویس‌ها چطور به هم وصل می‌شوند و چه چیزی چطور رفتار می‌کند.
(مرجع جزئیات هر پروتکل: `docs/` و `CHANGELOG.md`.)

## ۰) نمودار کلی

```mermaid
flowchart TB
  admin([ادمین]) -->|HTTPS 2053| panel
  subgraph S1["سرور ۱ (ورود)"]
    panel["sshplus-panel<br/>app.py + ui.js"]
    panel -->|می‌سازد/می‌خواند| data[("/etc/CK.VPN/data<br/>users, awg, wgu, hy2,<br/>reality, snell, mtp .json")]
    panel -->|نصب و تنظیم| ssh["SSH: OpenSSH + Dropbear<br/>(+ TLS با stunnel، Game)"]
    panel --> xray["Xray<br/>VLESS Reality"]
    panel --> awg["AmneziaWG (awg0)<br/>UDP"]
    panel --> wgu["WireGuard (ckwg0)<br/>UDP"]
    panel --> hy2["Hysteria 2 + Salamander<br/>UDP/QUIC"]
    panel --> snell["Snell (یک پروسه برای هر اکانت)"]
    panel --> mtp["MTProto (Telemt)"]
    panel -->|اشتراک /s/token| sub["صفحهٔ اشتراک + QR + لینک"]
    tun["sshplus-tunnel<br/>جدول ۱۰۰، mark 0x64، fail-closed"]
  end
  ssh -.->|Out = سرور ۲| tun
  xray -.-> tun
  awg -.-> tun
  wgu -.-> tun
  snell -.-> tun
  tun ==>|SSH / WireGuard| S2["سرور ۲ (خروج)"]
  S2 --> net((اینترنت))
  ssh --> net
  xray --> net
  awg --> net
  wgu --> net
  hy2 --> net
  snell --> net
  mtp --> net
  user([کاربر / CK Client]) -->|لینک یا .conf| sub
  user --> ssh & xray & awg & wgu & hy2 & snell & mtp
```

خط‌چین‌ها یعنی «Out = سرور ۲» (SSH، Reality، AmneziaWG، WireGuard، Snell). Hysteria 2 فقط In = سرور ۲ دارد و Out ندارد؛ MTProto در تانل نیست. ورود از سرور ۲ (In) در تانل جدا مدیریت می‌شود و در این نمودار نیامده.

## ۱) ساختار مخزن

| مسیر | کار |
|---|---|
| `installer/install.sh.in` | اسکلت نصب‌کننده (مرحله‌ها، تنظیمات). بلوک‌های بزرگ با `@@INCLUDE مسیر@@` جایگزین می‌شوند |
| `install.sh` | **خروجی ساخته‌شده، یک‌تکه**؛ همان چیزی که کاربر با `curl \| bash` می‌گیرد. دستی ویرایش نشود |
| `tools/build.py`، `build.sh` | ساخت `install.sh` از فایل‌های اصلی؛ `./build.sh --check` قبل از هر commit |
| `panel/app.py` | بک‌اند پنل (پایتون، بدون وابستگی سنگین) |
| `panel/index.html` | ظاهر پنل (HTML + CSS) |
| `panel/ui.js` | منطق رابط پنل (JavaScript) + ترجمهٔ انگلیسی (`EN`) |
| `scripts/` | اسکریپت‌هایی که در `/usr/local/bin` نصب می‌شوند (شل ورود، راه‌اندازی Dropbear/BadVPN/تانل/AWG، قوانین مسیریابی تانل، فایروال TLS) |
| `systemd/` | واحدهای سرویس |
| `tests/test_app.py` | تست‌های واحد بک‌اند (بدون نیاز به root) |
| `docs/` | مستندات هر پروتکل، چک‌لیست تست واقعی و همین نقشه |
| `ck-client/` | کلاینت CK (ویندوز Go، اندروید، iOS) و باینری‌های آمادهٔ `dist/` |
| `ck-verge/` | نسخهٔ مبتنی بر Clash Verge (ساخت با GitHub Actions) |
| `.github/workflows/` | ساخت و انتشار کلاینت‌ها |

## ۲) جای فایل‌ها روی سرور

همه‌چیزِ پنل زیر `/etc/CK.VPN` است؛ مسیرهای قدیمی symlink هستند:

| مسیر واقعی | مسیر قدیمی | محتوا |
|---|---|---|
| `/etc/CK.VPN/panel/` | `/opt/sshplus-panel` | کد پنل |
| `/etc/CK.VPN/data/` | `/etc/SSHPlus` | تنظیمات، اکانت‌ها، کلیدها، لینک‌های CK Client (`bundles.json`)، فایل‌های `shells.*`، کانفیگ‌ها |
| `/etc/CK.VPN/telemt/` | `/etc/telemt` | کانفیگ MTProto (Telemt) — عمداً بیرون از `data/` تا کاربر سرویس بتواند بخواندش |
| `/etc/CK.VPN/data/users.db` | `/root/users.db` | فهرست کاربران SSH |
| `/usr/local/bin/` | — | اسکریپت‌ها، شل‌های ورود (`sshplus-shell*`)، باینری‌های Xray/Snell/Telemt |
| `/var/log/sshplus/` | — | لاگ نصب و سرویس‌ها |

## ۳) سرویس‌ها (systemd)

| سرویس | نقش |
|---|---|
| `sshplus-panel` | پنل وب (پورت پیش‌فرض ۲۰۵۳، HTTPS) |
| `sshplus-dropbear` / `-t` | SSH معمولی؛ مستقیم / از مسیر تانل |
| `sshplus-dropbear-s` / `-ts` | پشت‌صحنهٔ TLS (فقط 127.0.0.1)؛ مستقیم / تانل |
| `sshplus-dropbear-g` | نمونهٔ جدا برای پورت Game |
| `sshplus-stunnel` | جلوی TLS برای SSH |
| `badvpn`, `badvpn-t` | UDPGW برای UDP روی SSH؛ مستقیم / تانل |
| `sshplus-tunnel`, `sshplus-tunnel-net` | لینک به سرور خروج و قوانین مسیریابی (fail-closed) |
| `sshplus-xray` | VLESS Reality |
| `sshplus-awg` | AmneziaWG |
| `sshplus-hy2` | Hysteria 2 (UDP/QUIC؛ بدون Out سرور ۲) |
| `sshplus-wgu` | WireGuard کاربران (اینترفیس `ckwg0`، زیرشبکهٔ 10.78.0.0/24؛ جدا از WireGuard تانل) |
| `sshplus-snell@<نام>` | یک پروسهٔ Snell برای هر اکانت (پورت و PSK جدا) |
| `sshplus-mtp` | MTProto تلگرام (Telemt) |

## ۴) مدل اکانت

- **SSH:** هر اکانت = *نوع* (Out: مستقیم یا از سرور ۲/تانل) × *اتصال* (معمولی+TLS، فقط معمولی، فقط TLS، Game، «معمولی+TLS+Game»).
  این ترکیب در **شل ورود** کاربر رمزگذاری می‌شود (`sshplus-shell`، `-t`، `-n`، `-tn`، `-s`، `-ts`، `-g`، `-a`)،
  و هر نمونهٔ Dropbear فقط شل‌هایی را می‌پذیرد که در `/etc/shells` اختصاصی خودش (`data/shells.*`) آمده است.
  پس مثلاً اکانت «فقط TLS» روی پورت معمولی رد می‌شود.
- **Reality / AmneziaWG / WireGuard / Hysteria 2 / Snell / MTProto:** هر کدام اکانت‌ها را در فایل تنظیم خودش نگه می‌دارد؛ پنل حجم، انقضا و حد دستگاه را اجرا می‌کند.
- **In / Out:** *In* = کاربر به کدام سرور وصل شود (سرور ۱ یا ۲)، *Out* = با IP کدام سرور خارج شود.
  ورودی از سرور ۲ با فوروارد پورت از سرور خروج انجام می‌شود؛ خروجی از سرور ۲ با تانل و علامت‌گذاری ترافیک.
- **لینک CK Client:** `/s/<توکن>` — لینک اشتراک هر کاربر SSH، یا لینک یکجا (SSH + Reality + Snell) از تب «لینک CK Client»،
  یا لینک تک‌اکانتی AmneziaWG/WireGuard (کلاینت `.conf` را فقط تکی می‌پذیرد).

## ۵) تانل و مسیریابی

جدول مسیریابی ۱۰۰، علامت `0x64`؛ اولویت قوانین: ۹۰ (علامت) · ۹۱ (مبدأ تانل) · ۹۵ (همتاهای AmneziaWG) · ۱۰۰ (uid کاربران تانل).
وقتی تانل قطع است مسیر `unreachable default` ترافیک تانلی را نشت نمی‌دهد (fail-closed، بدون خروج از IP سرور ۱).
همه را `scripts/sshplus-tunnel-net` (`base` / `mark` / `sync` / `clean`) مدیریت می‌کند.

## ۶) ساختار `panel/app.py`

یک فایل است ولی به این بخش‌ها تقسیم می‌شود (به ترتیب فایل، با جست‌وجوی عنوان بخش):
ثابت‌ها و shell ماتریس → کمکی‌های عمومی (`cmd`, `rjson/wjson`) → کاربران SSH → Snell → AmneziaWG → Reality (Xray) → MTProto →
تانل (In/Out) → TLS و دامنه → بکاپ → تلگرام → قالب‌ها و ساخت دسته‌ای → لینک اشتراک و باندل CK Client → تاریخچه/آمار → سرور HTTP و مسیرهای `/api/*`.
همگام‌سازی‌های پس‌زمینه (شمارش مصرف، قطع انقضا/حجم، حد IP) در چند thread جدا اجرا می‌شوند.

## ۷) ساخت، تست، انتشار

```bash
./build.sh            # ساخت install.sh
./build.sh --check    # قبل از commit: install.sh باید به‌روز باشد
python3 -m pytest tests -q
```

انتشار: شاخهٔ توسعه → PR → merge به `main`؛ کاربر با لینک `install.sh` نصب می‌کند.

## ۸) رفتار نصب‌کننده

۰) ترمیم dpkg نیمه‌کاره و تنظیم انتظار برای قفل apt (کرنل و ریبوت عمداً خودکار نیست؛ ارتقای دستی کرنل در تب AmneziaWG توضیح داده شده) →
۱) بررسی و نصب خودکار پیش‌نیازها، BadVPN، sysctl → ۲) Dropbear/SSH/اسکریپت‌ها → ۳) پنل → ۴) سرویس‌ها و گزارش نهایی.
اجرای دوباره امن است؛ کاربران و تنظیمات حفظ می‌شوند.
