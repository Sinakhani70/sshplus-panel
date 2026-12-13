const $=id=>document.getElementById(id);
// ---- language: fa (default) / en. Static labels: EN dictionary; paragraphs: data-th blocks; JS sentences: L(fa,en)
let LANG="fa"; try{LANG=localStorage.getItem("lang")==="en"?"en":"fa"}catch(e){}
const L=(fa,en)=>LANG==="en"?en:fa;
const EN={"پورت‌های SSH داخل لینک": "SSH ports in the link", "پورت‌هایی را که می‌خواهی در لینک باشند تیک بزن (برای هر اکانت فقط پورت‌هایی که به آن اکانت می‌خورند می‌آید). اگر هیچ‌کدام تیک نخورد، فقط اولین پورت هر اکانت در لینک می‌آید.": "Tick the ports you want in the link (each account only gets the ports that apply to it). If none is ticked, only the first port of each account goes in the link.", "📋 مشخصات اکانت": "📋 Account details", "ویرایش اکانت Hysteria 2": "Edit Hysteria 2 account", "🚀 Hysteria 2 (پروکسی سریع روی UDP / QUIC)": "🚀 Hysteria 2 (fast proxy over UDP / QUIC)", "نصب Hysteria 2": "Install Hysteria 2", "رمز جدید (لینک باید دوباره وارد شود)": "New password (the link must be imported again)", "پروتکل QUIC با کنترل ازدحام سریع، مناسب خطوط پرتلفات؛ ترافیک شبیه HTTP/3 است و برای هر اکانت یک نام کاربری و رمز جدا دارد. حجم و تاریخ انقضا شمرده می‌شود. گواهی خودامضا ساخته می‌شود و لینک اکانت اثرانگشت آن را دارد (بدون ایمن‌نبودن اتصال). محدودیت: خروج از سرور ۲ (Out) برای این پروتکل پشتیبانی نمی‌شود، چون یک پروسه است و مسیر هر کاربر را جدا نمی‌کند؛ ورود از سرور ۲ (In) هست. ترافیک با Salamander مبهم‌سازی می‌شود (QUIC ساده را بسیاری از ISPها می‌بندند). کلاینت باید Hysteria 2 باشد (CK Client، v2rayN، NekoBox، Hiddify، Clash Meta). نصب فقط با فشردن دکمه انجام می‌شود (فایل از GitHub دانلود و با SHA-256 چک می‌شود).": "A QUIC protocol with fast congestion control, good on lossy lines; its traffic looks like HTTP/3 and every account has its own user name and password. Volume and expiry are counted. A self-signed certificate is made and the account link carries its fingerprint (the connection is not left insecure). Limit: leaving through server 2 (Out) is not supported for this protocol, because it is one process and cannot route each user separately; entering through server 2 (In) works. Traffic is obfuscated with Salamander (many ISPs drop plain QUIC). The client must support Hysteria 2 (CK Client, v2rayN, NekoBox, Hiddify, Clash Meta). The install only happens when you press the button (the file is downloaded from GitHub and checked with SHA-256).", "ویرایش اکانت WireGuard": "Edit WireGuard account", "🔑 WireGuard (VPN کامل روی UDP)": "🔑 WireGuard (full VPN over UDP)", "نصب WireGuard": "Install WireGuard", "WireGuard استاندارد، با هر برنامهٔ WireGuard کار می‌کند. هر اکانت یک کلید و یک آدرس خودش را دارد و حجم و تاریخ انقضایش شمرده می‌شود؛ هر کلید فقط برای یک دستگاه است. توجه: WireGuard ساده مبهم‌سازی ندارد و فیلترینگ آن را راحت تشخیص می‌دهد؛ برای کاربران داخل ایران AmneziaWG مناسب‌تر است. نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear و Snell دست نمی‌زند.": "Standard WireGuard: works with any WireGuard app. Every account has its own key and address, and its volume and expiry are counted; one key is for one device only. Note: plain WireGuard has no obfuscation and censorship systems detect it easily; AmneziaWG suits users inside Iran better. The install only happens when you press the button and does not touch SSH, Dropbear or Snell.", "نصب کرنل ۶.۷+": "Install kernel 6.7+", "فقط اوبونتو؛ سرور را ری‌استارت نمی‌کند": "Ubuntu only; does not restart the server", "۱ · نام‌گذاری": "1 · Naming", "اکانت‌ها به شکل «پیشوند + شماره» ساخته می‌شوند، مثلاً cust1، cust2، …": "Accounts are named prefix + number, e.g. cust1, cust2, …", "۲ · مسیر و اتصال": "2 · Route and connection", "۳ · حجم و اعتبار": "3 · Quota and validity", "۱ · پروتکل‌ها": "1 · Protocols", "هر چندتا که می‌خواهی تیک بزن؛ با یک بار ساخت، همه با همین نام ساخته می‌شوند": "tick as many as you want; one click creates all of them under the same name", "۲ · مشخصات اکانت": "2 · Account details", "۳ · مسیر و اتصال": "3 · Route and connection", "۴ · حجم و اعتبار": "4 · Quota and validity", "حجم (GB | ۰ = نامحدود)": "Quota (GB | 0 = unlimited)", "🎮 معمولی + TLS + Game": "🎮 Normal + TLS + Game", "معمولی + TLS + Game": "Normal + TLS + Game", "⚠️ پورت Game Dropbear تنظیم نشده (تنظیمات سرور > پورت‌ها).": "⚠️ No game Dropbear port is set (Server settings > ports).", "هر اکانت لینک جدا": "one link per account", "همهٔ اکانت‌ها": "All accounts", "حداقل یک اکانت را تیک بزن.": "Tick at least one account.", "لینک CK Client برای این اکانت AmneziaWG (کپی شد). در CK Client وارد کن:": "CK Client link for this AmneziaWG account (copied). Import it in CK Client:", "لینک برای CK Client": "Link for CK Client", "کلید Snell": "Snell key", "➕ ساخت اکانت": "➕ Create account", "🔗 لینک CK Client": "🔗 CK Client link", "🔗 لینک یکجا برای CK Client": "🔗 One link for CK Client", "اکانت‌هایی را که می‌خواهی انتخاب کن و یک لینک بساز؛ آن را در CK Client وارد کن تا همهٔ آن اکانت‌ها یکجا اضافه شوند. SSH، Reality و Snell در یک لینک مشترک می‌آیند. CK Client کانفیگ AmneziaWG را فقط تک‌اکانتی می‌پذیرد، پس برای هر اکانت AmneziaWG که تیک بزنی یک لینک جدا هم ساخته می‌شود. MTProto در CK Client پشتیبانی نمی‌شود.": "Pick the accounts you want and create one link; import it in CK Client to add them all at once. SSH, Reality and Snell share one link. CK Client takes an AmneziaWG config only as a single account, so each AmneziaWG account you tick gets its own link. MTProto is not supported by CK Client.", "نام لینک (اختیاری)": "Link name (optional)", "انتخاب همه": "Select all", "هیچ‌کدام": "None", "ساخت لینک": "Create link", "لینک‌های ساخته‌شده": "Created links", "🌐 تانل": "🌐 Tunnel", "📈 آمار": "📈 Statistics", "⚙️ تنظیمات سرور": "⚙️ Server settings", "ورود / Login": "Login", "بستن": "Close", "ذخیره": "Save", "💾 ذخیره": "💾 Save", "ذخیره و ادامه": "Save and continue", "(ذخیره شده)": "(saved)", "وضعیت": "Status", "نوع": "Type", "فعال": "Active", "غیرفعال": "Disabled", "آنلاین / کل کاربران": "Online / Total users", "تانل / Dropbear تانل": "Tunnel / Tunnel Dropbear", "BBR / منابع": "BBR / Resources", "🔌 پورت‌های فعال:": "🔌 Active ports:", "رمز عبور": "Password", "🔐 تغییر رمز پیش‌فرض": "🔐 Change the default password", "رمز پیش‌فرض (admin) امن نیست. برای ادامه یک رمز جدید انتخاب کن (حداقل ۸ کاراکتر).": "The default password (admin) is not secure. Choose a new one to continue (at least 8 characters).", "رمز جدید": "New password", "تکرار رمز": "Repeat password", "➕ ساخت کاربر جدید": "➕ Create new user", "قالب:": "Template:", "— بدون قالب —": "— No template —", "💾 ذخیره فرم به‌عنوان قالب": "💾 Save form as template", "نام کاربری (انگلیسی)": "Username (English letters)", "پورت پیشنهادی": "Suggested port", "پورت پیشنهادی (فقط برای نمایش/کپی)": "Suggested port (display/copy only)", "حجم (GB | 0=نامحدود)": "Quota (GB | 0 = unlimited)", "روز اعتبار": "Validity (days)", "کاربر همزمان": "Concurrent users", "— به کدام سرور وصل شود": "— which server the user connects to", "— با IP کدام سرور خارج شود": "— whose IP the user leaves with", "سرور ۱": "Server 1", "سرور ۲": "Server 2", "سرور ۱ (این سرور)": "Server 1 (this server)", "سرور ۲ (سرور تانل)": "Server 2 (tunnel server)", "سرور ۲ (تانل نصب نیست)": "Server 2 (tunnel not installed)", "ایجاد اکانت": "Create account", "همه پورت‌ها": "All ports", "📦 ساخت دسته‌ای اکانت": "📦 Bulk account creation", "پیشوند نام": "Name prefix", "تعداد (۱ تا ۲۰۰)": "Count (1 to 200)", "شروع شماره": "Start number", "رمز (خالی = تصادفی برای هر اکانت)": "Password (empty = random per account)", "ایجاد اکانت‌ها": "Create accounts", "📋 لیست کاربران": "📋 Users", "📋 کپی": "📋 Copy", "⬇️ دانلود CSV": "⬇️ Download CSV", "ویرایش کاربر": "Edit user", "رمز جدید (خالی = بدون تغییر)": "New password (empty = unchanged)", "تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر": "Renew: validity from today (days) — empty/0 = unchanged", "صفر کردن ترافیک مصرفی": "Reset used traffic", "با تغییر In/Out اتصال‌های فعال این کاربر قطع می‌شوند.": "Changing In/Out cuts this user's active connections.", "لینک اشتراک و QR": "Subscription link & QR", "🔗 باز کردن": "🔗 Open", "🌐 وضعیت تانل": "🌐 Tunnel status", "🚀 نصب و اتصال تانل (یک کلیک)": "🚀 Install & connect the tunnel (one click)", "IP یا دامنه‌ی سرور جدید (خروجی)": "IP or domain of the new (exit) server", "پورت SSH": "SSH port", "کاربر (باید root باشد)": "User (must be root)", "رمز SSH سرور جدید": "SSH password of the new server", "⚡ نصب و برقراری تانل": "⚡ Install & connect the tunnel", "♻️ نصب مجدد / تغییر سرور": "♻️ Reinstall / change server", "⏳ در حال نصب...": "⏳ Installing...", "🔍 تست خروجی": "🔍 Test exit", "🔄 ری‌استارت تانل": "🔄 Restart tunnel", "🗑️ حذف تانل": "🗑️ Remove tunnel", "تانل نصب نشده": "Tunnel not installed", "🟢 متصل": "🟢 Connected", "🔴 قطع / در حال اتصال": "🔴 Down / connecting", "هنوز تانلی تنظیم نشده. فرم کناری را پر کن.": "No tunnel is configured yet. Fill in the form beside this.", "↔️ مسیر دوطرفه (همیشه فعال)": "↔️ Two-way routing (always on)", "🔌 هماهنگی پورت‌ها و فایروال دو سرور": "🔌 Port coordination & firewalls (both servers)", "پورت سرور ۱": "Port on server 1", "پورت روی سرور ۲": "Port on server 2", "Dropbear تانل": "Tunnel Dropbear", "SSH دوم": "2nd SSH", "هم‌شماره": "Same number", "جابه‌جا شد (مشغول بود)": "Moved (port was busy)", "منتشر نشد": "Not published", "هنوز پورتی منتشر نشده": "No port published yet", "اگر پورت Dropbear این سرور را برنامه‌ی دیگری گرفته باشد، خودکار با پورت آزاد عوض می‌شود. اگر پورتی روی سرور ۲ مشغول باشد، با شماره‌ی دیگری روی سرور ۲ منتشر می‌شود (پورت‌های این سرور و کانفیگ کلاینت‌های فعلی تغییر نمی‌کنند). فایروال (ufw یا firewalld) هر دو سرور برای پورت‌ها باز می‌شود. همین بررسی خودکار هم با هر راه‌اندازی پنل، نصب تانل و تغییر پورت انجام می‌شود.": "If another program has taken this server's Dropbear port, it is replaced by a free one automatically. If a port is busy on server 2, it is published there under another number (this server's ports and existing client configs do not change). The firewall (ufw or firewalld) of both servers is opened for the ports. The same check also runs automatically on every panel start, tunnel install and port change.", "🔍 بررسی و رفع تداخل + به‌روزرسانی فایروال هر دو سرور": "🔍 Check & fix conflicts + update the firewalls of both servers", "📜 مراحل نصب": "📜 Installation steps", "هنوز نصبی انجام نشده.": "No installation has been run yet.", "🌐 وضعیت تانل (۲۴ ساعت گذشته)": "🌐 Tunnel status (last 24 hours)", "خط آبی: تأخیر (ms) · نوار قرمز: تانل قطع بوده": "Blue line: latency (ms) · red bar: the tunnel was down", "🖥️ بار سرور (۲۴ ساعت)": "🖥️ Server load (24 h)", "آبی: CPU · نارنجی: RAM": "Blue: CPU · orange: RAM", "📊 مصرف روزانه‌ی کل (۱۴ روز)": "📊 Total daily traffic (14 days)", "🏆 پرمصرف‌ترین کاربران (۷ روز)": "🏆 Top users (7 days)", "تانلی تنظیم نشده یا هنوز نمونه‌ای ثبت نشده (هر دقیقه ثبت می‌شود).": "No tunnel configured or no sample recorded yet (one sample per minute).", "هنوز داده‌ای ثبت نشده": "No data recorded yet", "داده‌ای ثبت نشده": "No data recorded", "🚀 BBR (کنترل ازدحام TCP)": "🚀 BBR (TCP congestion control)", "الگوریتم فعلی": "Current algorithm", "کرنل پشتیبانی نمی‌کند": "Kernel does not support it", "⛔ خاموش کردن BBR": "⛔ Turn BBR off", "🚀 روشن کردن BBR": "🚀 Turn BBR on", "روی اتصال‌های جدید اثر می‌گذارد؛ اتصال‌های فعلی تا اتصال مجدد با الگوریتم قبلی می‌مانند.": "Applies to new connections; existing connections keep the previous algorithm until they reconnect.", "👤 نام کاربری و رمز ادمین پنل": "👤 Panel admin username & password", "نام کاربری ادمین": "Admin username", "رمز جدید ادمین": "New admin password", "🔌 پورت‌های OpenSSH و Dropbear (حداکثر ۶ پورت)": "🔌 OpenSSH & Dropbear ports (max 6)", "پورت SSH دوم": "Second SSH port", "پورت SSH اصلی (پنل)": "Main SSH port (panel)", "🌐 پورت‌های Dropbear مخصوص اکانت تانل (حداکثر ۴)": "🌐 Dropbear ports for tunnel accounts (max 4)", "ذخیره پورت‌ها (اتصال‌های Dropbear لحظه‌ای قطع می‌شوند)": "Save ports (Dropbear connections are briefly dropped)", "پورت (TCP داخل تونل)": "Port (TCP inside the tunnel)", "0.0.0.0 (عمومی)": "0.0.0.0 (public)", "127.0.0.1 (امن)": "127.0.0.1 (safe)", "ذخیره و ری‌استارت BadVPN": "Save and restart BadVPN", "🔒 HTTPS و گواهی": "🔒 HTTPS & certificate", "گواهی (fullchain، فرمت PEM)": "Certificate (fullchain, PEM format)", "کلید خصوصی (PEM)": "Private key (PEM)", "آپلود گواهی": "Upload certificate", "💾 بکاپ و بازیابی": "💾 Backup & restore", "کاربران، حجم‌ها، تنظیمات، پورت‌ها، کلید تانل و تلگرام در یک فایل رمزنگاری‌شده. پسفریز را گم نکن؛ بدون آن فایل قابل بازیابی نیست.": "Users, quotas, settings, ports, the tunnel key and Telegram in one encrypted file. Do not lose the passphrase; without it the file cannot be restored.", "پسفریز (حداقل ۶ کاراکتر)": "Passphrase (at least 6 characters)", "⬇️ دانلود بکاپ": "⬇️ Download backup", "بازیابی از فایل بکاپ (.ckbk)": "Restore from backup file (.ckbk)", "⬆️ بازیابی (پنل ری‌استارت می‌شود)": "⬆️ Restore (the panel restarts)", "🤖 ربات و هشدار تلگرام": "🤖 Telegram bot & alerts", "توکن ربات": "Bot token", "پسفریز بکاپ خودکار": "Automatic backup passphrase", "ساعت بکاپ روزانه (۰ تا ۲۳)": "Daily backup hour (0 to 23)", "قطع/وصل تانل": "Tunnel down/up", "۹۰٪ و پر شدن حجم": "90% and quota full", "نزدیک/پایان انقضا": "Expiry near/reached", "فشار CPU/RAM": "High CPU/RAM load", "بکاپ روزانه به تلگرام": "Daily backup to Telegram", "📨 پیام آزمایشی": "📨 Test message", "🔎 پیدا کردن Chat ID": "🔎 Find Chat ID", "💾 ارسال بکاپ همین حالا": "💾 Send a backup now", "ℹ️ نحوه‌ی کار": "ℹ️ How it works", "رمز باید حداقل ۸ کاراکتر و غیر از admin باشد": "The password must be at least 8 characters and not 'admin'", "تکرار رمز یکسان نیست": "The passwords do not match", "تلاش‌های ناموفق زیاد؛ ۵ دقیقه صبر کنید": "Too many failed attempts; wait 5 minutes", "نام کاربری یا رمز عبور اشتباه است": "Wrong username or password", "پورت‌ها ذخیره شد": "Ports saved", "BadVPN به‌روز شد": "BadVPN updated", "نام کاربری یا رمز جدید را وارد کنید": "Enter a new username or password", "مشخصات ورود تغییر کرد": "Login details changed", "IP و رمز سرور جدید را وارد کن": "Enter the IP and password of the new server", "گواهی جدید فعال شد (اتصال‌های بعدی از آن استفاده می‌کنند)": "New certificate activated (new connections will use it)", "پسفریز حداقل ۶ کاراکتر": "The passphrase must be at least 6 characters", "فایل بکاپ را انتخاب کن": "Choose the backup file", "پسفریز را وارد کن": "Enter the passphrase", "بازیابی تنظیمات و کاربران فعلی را بازنویسی می‌کند. ادامه؟": "Restore will overwrite the current settings and users. Continue?", "ذخیره شد": "Saved", "پیام ارسال شد": "Message sent", "ارسال نشد: توکن/Chat ID یا دسترسی به تلگرام (مستقیم و از مسیر تانل) را بررسی کن": "Not sent: check the token/Chat ID or the connection to Telegram (direct and through the tunnel)", "پیامی پیدا نشد. اول به ربات پیام /start بده و دوباره امتحان کن": "No message found. First send /start to the bot, then try again", "بکاپ به تلگرام ارسال شد": "Backup sent to Telegram", "نام قالب:": "Template name:", "پیشوند نام را وارد کن": "Enter a name prefix", "⏳ در حال ساخت...": "⏳ Creating...", "لینک هنوز ساخته نشده؛ چند ثانیه بعد دوباره امتحان کن": "The link has not been created yet; try again in a few seconds", "QR در دسترس نیست": "QR unavailable", "ری‌استارت شد؛ چند ثانیه بعد وضعیت را ببین": "Restarted; check the status in a few seconds", "تانل حذف شود؟ اکانت‌های تانل به «مستقیم» تبدیل می‌شوند.": "Remove the tunnel? Tunnel accounts will become “Direct”.", "✔ تانل برقرار شد. در «ساخت کاربر» برای Out گزینه‌ی «سرور ۲» را انتخاب کن.": "✔ The tunnel is up. In “Create new user” choose “Server 2” for Out.", "✖ نصب ناموفق بود؛ تغییری روی کاربران فعلی اعمال نشد.": "✖ Installation failed; no change was made to existing users.", "تانل سالم است": "Tunnel is healthy", "بررسی ابزارهای لازم": "Checking the required tools", "ساخت کلید SSH مخصوص تانل": "Creating the tunnel's SSH key", "تست ورود با کلید": "Testing the key login", "آماده‌سازی سرور مقصد (PermitTunnel / فوروارد / NAT)": "Preparing the exit server (PermitTunnel / forwarding / NAT)", "راه‌اندازی تانل روی این سرور": "Starting the tunnel on this server", "انتظار برای برقراری تانل": "Waiting for the tunnel to come up", "تست خروجی اینترنت از مسیر تانل": "Testing internet access through the tunnel", "خطای داخلی": "Internal error", "رمز عبور یا نام کاربری اشتباه است (wrong password/user)": "Wrong password or username", "کاربر باید root باشد (برای ساخت کارت شبکه تانل)": "The user must be root (needed to create the tunnel network device)", "کلید SSH روی سرور مقصد نصب شد (رمز ذخیره نمی‌شود)": "SSH key installed on the exit server (the password is not stored)", "PermitTunnel + ip_forward + NAT روی سرور مقصد فعال شد": "PermitTunnel + ip_forward + NAT enabled on the exit server", "تانل برقرار است ولی تست اینترنت از مسیر تانل جواب نداد (سرور مقصد اینترنت دارد؟)": "The tunnel is up but the internet test through it got no answer (does the exit server have internet?)", "📋 لینک اشتراک (برای برنامه‌ها)": "📋 Subscription link (for apps)", "📋 متن ساده": "📋 Plain-text list", "📋 لینک SSH": "📋 SSH link", "📋 لینک SSH (base64)": "📋 SSH link (base64 login)", "🔗 باز کردن صفحه": "🔗 Open the page", "اگر برنامه‌ی تانل لینک را نپذیرفت، یکی از حالت‌های دیگر را امتحان کن. برنامه‌هایی که گواهی self-signed را رد می‌کنند به گواهی معتبر نیاز دارند، یا لینک اشتراک را روی HTTP ساده فعال کن (تنظیمات ← HTTPS).": "If a tunnel app does not accept the link, try one of the other formats. Apps that reject a self-signed certificate need a valid certificate, or enable the subscription link over plain HTTP (Settings → HTTPS).", "اجازه‌ی لینک اشتراک روی HTTP ساده (برای برنامه‌هایی که گواهی self-signed را نمی‌پذیرند)": "Allow the subscription link over plain HTTP (for apps that do not accept a self-signed certificate)", "⚠️ رمز اکانت داخل لینک است و روی HTTP ساده در مسیر قابل شنود است. فقط در صورت نیاز روشن کن؛ بقیه‌ی پنل همیشه HTTPS می‌ماند.": "⚠️ The account password is inside the link and can be sniffed on the way over plain HTTP. Turn it on only if you need it; the rest of the panel always stays HTTPS.", "🔒 TLS و دامنه": "🔒 TLS & Domain", "نوع اتصال": "Connection type", "فقط TLS": "TLS only", "🔒 SSH روی TLS": "🔒 SSH over TLS", "فعال‌سازی SSH روی TLS": "Enable SSH over TLS", "پورت(های) TLS اکانت‌های معمولی (با کاما جدا کن)": "TLS port(s) for normal accounts (comma-separated)", "پورت(های) TLS اکانت‌های تانل": "TLS port(s) for tunnel accounts", "💾 ذخیره‌ی پورت‌ها": "💾 Save ports", "📜 گواهی فعلی": "📜 Current certificate", "↩️ بازگشت به گواهی self-signed": "↩️ Back to a self-signed certificate", "🌍 دامنه و گواهی (یک‌کلیک)": "🌍 Domain and certificate (one click)", "منبع دامنه": "Domain source", "دامنه‌ی رایگان (خودکار)": "Free domain (automatic)", "دامنه‌ی خودم را دارم": "I have my own domain", "ایمیل (اختیاری؛ برای هشدار انقضا از Let's Encrypt)": "E-mail (optional; Let's Encrypt expiry warnings)", "سرویس دامنه‌ی رایگان": "Free-domain service", "sslip.io — بدون ثبت‌نام": "sslip.io — no sign-up", "nip.io — بدون ثبت‌نام": "nip.io — no sign-up", "DuckDNS — زیردامنه‌ی ثابت (حساب رایگان لازم است)": "DuckDNS — fixed sub-domain (free account needed)", "سرویس wildcard-DNS دیگر (خودت وارد کن)": "Another wildcard-DNS service (enter it yourself)", "نام زیردامنه در DuckDNS": "DuckDNS sub-domain name", "توکن DuckDNS": "DuckDNS token", "پسوند سرویس (مثلاً sslip.io)": "Service suffix (e.g. sslip.io)", "دامنه‌ی شما": "Your domain", "⚡ دریافت دامنه و گواهی": "⚡ Get domain and certificate", "⏳ در حال دریافت...": "⏳ Working...", "⬆️ آپلود گواهی دلخواه (PEM)": "⬆️ Upload your own certificate (PEM)", "دامنه‌ی این گواهی (برای لینک‌ها و SNI)": "Domain of this certificate (used in links and SNI)", "🔒 رفتن به تب TLS و دامنه": "🔒 Go to the TLS & Domain tab", "پنل روی همین پورت HTTPS است (آدرس http قدیمی خودکار به https می‌رود). گواهی و دامنه در تب «TLS و دامنه» مدیریت می‌شود (یک گواهی برای HTTPS پنل و SSH روی TLS)؛ گواهی پیش‌فرض self-signed است و مرورگر هشدار می‌دهد.": "The panel uses HTTPS on this same port (an old http address redirects to https automatically). The certificate and domain are managed in the “TLS & Domain” tab (one certificate for the panel's HTTPS and for SSH over TLS); the default certificate is self-signed and the browser shows a warning.", "خاموش": "Off", "🟢 فعال": "🟢 Active", "🔴 سرویس بالا نیست": "🔴 Service is not running", "دامنه را وارد کن": "Enter the domain", "به گواهی self-signed برگردیم؟ دامنه‌ی فعلی پاک می‌شود.": "Go back to a self-signed certificate? The current domain will be cleared.", "معمولی + TLS": "Normal + TLS", "فقط معمولی": "Normal only", "🔄 تمدید گواهی": "🔄 Renew certificate", "گواهی همین حالا از Let's Encrypt دوباره صادر شود؟ (تمدید خودکار هم هر روز بررسی می‌شود؛ این دکمه برای تمدید فوری است.)": "Re-issue the certificate from Let's Encrypt right now? (Automatic renewal is also checked every day; this button is for an immediate renewal.)", "حداکثر اتصال هم‌زمان از هر IP روی پورت‌های TLS (۰ = بدون محدودیت)": "Max simultaneous connections per IP on the TLS ports (0 = no limit)", "حالت آزمایشی Let's Encrypt (staging): برای امتحان کردن مراحل بدون مصرف سقف؛ گواهی آن معتبر نیست": "Let's Encrypt test mode (staging): to try the steps without using the rate limit; its certificate is not trusted", "📋 مشخصات TLS (ورود دستی)": "📋 TLS details (manual entry)", "نوع تانل": "Tunnel type", "WireGuard — سریع (UDP، پیشنهادی)": "WireGuard — fast (UDP, recommended)", "SSH — سازگار (TCP، کندتر)": "SSH — compatible (TCP, slower)", "⬆️ به‌روزرسانی سرور مقصد": "⬆️ Update exit server", "🛡️ آدرس‌های مجاز برای ورود به پنل": "🛡️ Addresses allowed to open the panel", "فقط این آدرس‌ها (یا محدوده‌ها مثل 203.0.113.0/24) به پنل می‌رسند؛ خالی یعنی همه. هر آدرس در یک خط یا جدا با ویرگول. آدرس فعلی خودت باید در لیست باشد. لینک‌های اشتراک کاربران همیشه باز می‌مانند.": "Only these addresses (or ranges such as 203.0.113.0/24) can reach the panel; empty means everybody. One address per line or separated by commas. Your own current address must be in the list. Users' subscription links always stay reachable.", "ذخیره‌ی آدرس‌های مجاز": "Save allowed addresses", "اگر قفل شدی، روی سرور بزن: ": "If you lock yourself out, run on the server: ", "اگر قفل شدی، روی سرور بزن:": "If you lock yourself out, run on the server:", "🎮 Game Profile (پینگ پایدار)": "🎮 Game Profile (stable ping)", "فعال‌سازی Game Profile": "Enable Game Profile", "تنظیمات OpenSSH (اختیاری)": "OpenSSH settings (optional)", "اعمال Compression no، UseDNS no و IPQoS lowdelay روی OpenSSH": "Apply Compression no, UseDNS no and IPQoS lowdelay to OpenSSH", "اعمال روی OpenSSH (sshd را reload می‌کند)": "Apply to OpenSSH (reloads sshd)", "Send buffer (بایت، ۰ = پیش‌فرض)": "Send buffer (bytes, 0 = default)", "فقط تنظیمات صف و ارسال همین سرور را برای تأخیر کمتر عوض می‌کند: fq به‌جای صف پیش‌فرض، BBR، tcp_notsent_lowat=16384 و tcp_slow_start_after_idle=0. مقدارهای قبلی ذخیره می‌شوند و با خاموش کردن دقیقاً برمی‌گردند. این تنظیمات جیتر مسیر اپراتور گوشی تا سرور را درست نمی‌کنند؛ برای تشخیص آن از «مانیتور شبکه» استفاده کن.": "Only changes this server's queue and sending settings to lower latency: fq instead of the default queue, BBR, tcp_notsent_lowat=16384 and tcp_slow_start_after_idle=0. The previous values are saved and restored exactly when you turn it off. These settings cannot fix jitter on the mobile operator path between the phone and the server; use the network monitor to tell the two apart.", "Compression no و UseDNS no در sshd فقط به‌صورت سراسری ممکن‌اند و روی همه‌ی پورت‌های SSH (پورت اصلی شما هم) اثر می‌گذارند. IPQoS lowdelay فقط روی پورت‌های SSH همین پنل اعمال می‌شود. اعمال، sshd را reload می‌کند (نشست‌های باز قطع نمی‌شوند). Dropbear به این تنظیمات ربطی ندارد.": "In sshd, Compression no and UseDNS no can only be global, so they also apply to every other SSH port (your main port included). IPQoS lowdelay is applied only to this panel's SSH ports. Applying reloads sshd (open sessions are not dropped). Dropbear is not affected by these settings.", "فقط رمزهای سبک chacha20-poly1305 و aes128-gcm (روی همه‌ی پورت‌های OpenSSH؛ کلاینت‌های قدیمی ممکن است وصل نشوند)": "Only the light ciphers chacha20-poly1305 and aes128-gcm (on all OpenSSH ports; old clients may fail to connect)", "🎮 Game (پورت جدا)": "🎮 Game (own port)", "Game DB 1 (اکانت‌های Game)": "Game DB 1 (Game accounts)", "🛰️ مانیتور شبکه": "🛰️ Network monitor", "فعال‌سازی پایش پینگ": "Enable ping monitoring", "هدف‌ها (حداکثر ۳، با ویرگول)": "Targets (up to 3, comma separated)", "میانگین RTT به میلی‌ثانیه (۱۲ ساعت گذشته)؛ هر خط یک هدف": "Mean RTT in milliseconds (last 12 hours); one line per target", "پکت‌لاس به درصد": "Packet loss in percent", "نشست‌های متصل (RTT از TCP همین سرور)": "Connected sessions (RTT from this server's TCP stack)", "پینگ از همین سرور به هدف‌ها (هر دقیقه ۱۰ بسته). این مسیر «سرور تا هدف» را می‌سنجد و مسیر گوشی تا سرور را نشان نمی‌دهد؛ برای آن جدول نشست‌ها در پایین (RTT از TCP همین سرور) را ببین. جیتر = میانگین اختلاف پاسخ‌های پشت‌سرهم.": "Ping from this server to the targets (10 packets per minute). This measures server-to-target, not the phone-to-server path; for that, see the sessions table below (RTT from this server's own TCP stack). Jitter = mean absolute difference between consecutive replies.", "تعداد IP همزمان": "Concurrent IPs", "UDP MTU: دیتاگرامی بزرگ‌تر از این مقدار، کل نشست UDPGW (همه‌ی جریان‌های UDP آن کلاینت) را قطع می‌کند و بازی وارد لابی نمی‌شود؛ ۱۵۰۰ پیشنهاد می‌شود چون بازی‌ها تا حدود ۱۴۷۲ بایت می‌فرستند.": "UDP MTU: a datagram larger than this resets the whole UDPGW session (every UDP flow of that client) and the game cannot enter the lobby; 1500 is recommended because games send up to about 1472 bytes.", "جریان‌های UDP خروجی (UDPGW، زنده)": "Outgoing UDP flows (UDPGW, live)", "وقتی بازی را باز می‌کنی اینجا می‌بینی بازی UDP می‌فرستد یا نه و سرور بازی جواب می‌دهد یا نه. اگر بازی پینگ نشان نمی‌دهد: «بدون جواب» یعنی بسته رفته ولی جوابی برنگشته؛ نبودن جریان یعنی بازی اصلاً UDP از UDPGW نمی‌فرستد (مثلاً UDPGW در کلاینت خاموش است یا بازی پینگ را با ICMP می‌سنجد که از SSH عبور نمی‌کند).": "When you open the game you can see here whether it sends UDP and whether the game server answers. If the game shows no ping: \"no reply\" means packets went out and nothing came back; no flows at all means the game sends no UDP through UDPGW (for example UDPGW is off in the client, or the game measures ping with ICMP, which cannot pass through SSH).", "ثبت ترافیک UDP (برای وقتی جدول بالا کار نمی‌کند)": "Record UDP traffic (for when the table above does not work)", "دکمه را بزن و در همین ۸ ثانیه در بازی وارد لابی یا مچ شو. برای هر مقصد می‌شمارد چند بسته رفت و چند بسته برگشت؛ فقط سرآیند بسته‌ها خوانده می‌شود، نه محتوا. DNS جدا شمرده می‌شود.": "Press the button and, during these 8 seconds, enter the lobby or a match in the game. For each destination it counts how many packets went out and how many came back; only packet headers are read, never the content. DNS is counted separately.", "ثبت ۸ ثانیه ترافیک UDP": "Record 8 s of UDP traffic", "🐚 Snell (پروتکل Surge)": "🐚 Snell (Surge protocol)", "یک پراکسی جدا از SSH با یک کلید مشترک (PSK) برای همه. حساب جدا، حجم و تاریخ انقضا برای هر کاربر ندارد. کلاینت لازم دارد: Surge، Shadowrocket، Stash یا Loon (Amnezia/HTTP Injector با آن کار نمی‌کنند). فایل snell-server بسته‌متن است و موقع نصب از سرور خود Surge دانلود می‌شود. به SSH و Dropbear دست نمی‌زند.": "A proxy separate from SSH with one shared key (PSK) for everyone: no per-user account, quota or expiry. Needs a client: Surge, Shadowrocket, Stash or Loon (Amnezia/HTTP Injector do not work with it). snell-server is closed source and is downloaded from Surge's own server at install time. It does not touch SSH or Dropbear.", "نصب Snell": "Install Snell", "کلید جدید (PSK)": "New key (PSK)", "فعال‌سازی": "Enable", "کلیدها (پورت + PSK)": "Keys (port + PSK)", "هر کلید یک پورت و یک PSK جدا دارد و فقط به یک اکانت داده می‌شود (Snell کاربر ندارد؛ حجم و زمان هر اکانت از همین کلید شمرده می‌شود). اول کلید بساز، بعد هنگام ساخت کاربر یکی از کلیدهای آزاد را انتخاب کن.": "Every key has its own port and PSK and is given to one account only (Snell has no users; each account's volume and time are counted from its key). Create keys first, then pick a free one when creating a user.", "ساخت کلید": "Create key", "ویرایش اکانت Snell": "Edit Snell account", "کلید (پورت + PSK)": "Key (port + PSK)", "بدون انقضا": "No expiry", "دانلود فایل:": "Download file:", "همه (v1–v5 کنار هم)": "All (v1-v5 side by side)", "ویرایش اکانت AmneziaWG": "Edit AmneziaWG account", "کلید جدید برای دستگاه (کانفیگ باید دوباره وارد شود)": "New key for the device (the config must be imported again)", "🛡️ AmneziaWG 3.1 (VPN کامل روی UDP)": "🛡️ AmneziaWG 3.1 (full VPN over UDP)", "WireGuard با ترافیک مبهم‌شده. همهٔ ترافیک گوشی (UDP، پینگ بازی و ICMP) را می‌برد. هر اکانت یک کلید و یک آدرس خودش را دارد و حجم و تاریخ انقضایش شمرده می‌شود؛ هر کلید فقط برای یک دستگاه است (برای دستگاه دوم یک اکانت دیگر بساز). کلاینت باید AmneziaWG با پشتیبانی همین نسخه باشد (۳.۱ یا ۲.۰). نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear و Snell دست نمی‌زند.": "WireGuard with obfuscated traffic. It carries all of the phone's traffic (UDP, game ping and ICMP). Every account has its own key and address, and its volume and expiry are counted; a key is for one device only (make another account for a second device). The client must be AmneziaWG with support for the same version (3.1 or 2.0). Installation only happens when you press the button and does not touch SSH, Dropbear or Snell.", "نصب AmneziaWG": "Install AmneziaWG", "⚠️ پیش‌نیاز مهم: کرنل ۶.۷ یا بالاتر (برای پروفایل ۳.۱)": "⚠️ Important prerequisite: kernel 6.7 or newer (for the 3.1 profile)", "نسخهٔ کرنل لازم: ۶.۷ یا بالاتر. با دستور uname -r نسخهٔ فعلی کرنل سرور را ببین (مثلاً 5.15.0-204-generic یعنی کرنل ۵.۱۵ و کافی نیست).": "Kernel version needed: 6.7 or newer. See the server's current kernel with uname -r (for example 5.15.0-204-generic means kernel 5.15 and is not enough).", "نسخه‌هایی که از اوبونتو می‌گیری (از حافظه؛ قبل از نصب با apt-cache policy ببین): اوبونتو ۲۲.۰۴ با بستهٔ HWE معمولاً کرنل ۶.۸؛ اوبونتو ۲۴.۰۴ کرنل پیش‌فرضش ۶.۸ است و نیازی به ارتقا ندارد؛ اوبونتو ۲۰.۰۴ بالاتر از ۵.۱۵ ندارد (پروفایل ۲.۰ را بگیر).": "Versions you get from Ubuntu (from memory; check with apt-cache policy before installing): Ubuntu 22.04 with the HWE package usually gets kernel 6.8; Ubuntu 24.04's default kernel is 6.8 and needs no upgrade; Ubuntu 20.04 has nothing above 5.15 (use the 2.0 profile).", "اگر کرنل کمتر است، یا کرنل را دستی ارتقا بده و سرور را خودت و آگاهانه ری‌استارت کن (پنل هرگز ری‌استارت نمی‌کند)، یا پروفایل ۲.۰ را انتخاب کن. ری‌استارت، SSH و Dropbear و Snell و پنل را ۱ تا ۳ دقیقه قطع می‌کند؛ قبلش به کنسول پنل هاست دسترسی داشته باش (کرنل قبلی در GRUB می‌ماند و راه برگشت است).": "If the kernel is older, either upgrade it by hand and restart the server yourself, knowingly (the panel never restarts it), or choose the 2.0 profile. A restart cuts SSH, Dropbear, Snell and the panel for 1 to 3 minutes; have access to your host's console first (the old kernel stays in GRUB as a way back).", "دستورهای نصب کرنل برای اوبونتو ۲۲.۰۴ (به ترتیب):": "Kernel install commands for Ubuntu 22.04 (in order):", "بعد از ری‌استارت: uname -r باید ۶.۷ یا بالاتر باشد؛ سپس همین تب، پروفایل ۳.۱، «فعال‌سازی». دستور dkms status قبل از ری‌استارت باید ماژول amneziawg را برای کرنل جدید نشان بدهد؛ اگر نشان نداد ری‌استارت نکن.": "After the restart: uname -r must show 6.7 or newer; then this tab, profile 3.1, \"Enable\". Before the restart dkms status must show the amneziawg module for the new kernel; if it does not, do not restart.", "ویرایش اکانت Reality": "Edit Reality account", "UUID جدید (لینک و کانفیگ باید دوباره وارد شود)": "New UUID (the link and config must be imported again)", "نصب Xray": "Install Xray", "فعال‌سازی خودکار": "Enable (automatic)", "تعداد IP همزمان (۰ = نامحدود)": "Simultaneous IPs (0 = unlimited)", "VLESS با Reality و XTLS-Vision: ترافیک شبیه اتصال TLS واقعی به یک سایت معروف است و روی TCP کار می‌کند. «فعال‌سازی» خودکار بهترین تنظیم را می‌سازد: پورت آزاد (اول ۴۴۳)، سریع‌ترین سایت پوششی که از خود سرور با TLS 1.3 و HTTP/2 جواب می‌دهد، و کلیدهای تازه. هر اکانت یک UUID دارد و حجم و تاریخ انقضایش شمرده می‌شود. تعداد IP همزمان هر اکانت قابل تنظیم است (۰ = نامحدود): IPهای اضافهٔ جدیدتر ۵ دقیقه بلاک می‌شوند؛ این از لاگ دسترسی Xray و جدول اتصال سرور خوانده می‌شود. نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear، Snell و AmneziaWG دست نمی‌زند.": "VLESS with Reality and XTLS-Vision: the traffic looks like a real TLS connection to a well-known site and runs over TCP. The automatic \"Enable\" builds the best setup: a free port (443 first), the fastest camouflage site that answers with TLS 1.3 and HTTP/2 from the server itself, and fresh keys. Every account has a UUID and its volume and expiry are counted. The number of simultaneous client IPs per account can be set (0 = unlimited): extra, newer IPs are blocked for 5 minutes; this is read from Xray's access log and the server's connection table. Installation only happens when you press the button and does not touch SSH, Dropbear, Snell or AmneziaWG.", "ویرایش اکانت MTProto": "Edit MTProto account", "رمز (secret) جدید؛ لینک باید دوباره وارد شود": "New secret; the link must be imported again", "✈️ MTProto تلگرام": "✈️ Telegram MTProto", "✈️ پروکسی MTProto تلگرام (Telemt)": "✈️ Telegram MTProto proxy (Telemt)", "فقط MTProto با Fake-TLS (بدون SOCKS5 و بدون وب). هر اکانت یک secret جدا دارد و حجم، تاریخ انقضا و تعداد IP همزمان را خود Telemt اعمال می‌کند. «فعال‌سازی» پورت آزاد و دامنهٔ پوششی را خودکار انتخاب می‌کند. لینک اکانت را در تلگرام باز کن.": "MTProto with Fake-TLS only (no SOCKS5, no web). Every account has its own secret, and Telemt itself enforces the volume, the expiry date and the simultaneous-IP limit. “Enable” picks a free port and the cover domain automatically. Open an account's link in Telegram.", "نصب Telemt": "Install Telemt"}, ENP=[["ویرایش: {0}", "Edit: {0}"], ["پورت‌های فعال sshd: {0} (پورت‌هایی که بیرون از پنل تعریف شده‌اند، مثل پورت اصلی شما، دست نمی‌خورند)", "Active sshd ports: {0} (ports defined outside the panel, such as your own main port, are never touched)"], ["دسترس‌پذیری ۲۴ ساعت: {0}٪ · میانگین تأخیر: {1} ms · {2} نمونه قطع", "24 h availability: {0}% · average latency: {1} ms · {2} samples down"], ["بازیابی انجام شد ({0} کاربر). پنل چند ثانیه دیگر ری‌استارت می‌شود؛ دوباره وارد شو.", "Restore finished ({0} users). The panel restarts in a few seconds; log in again."], ["ارسال نشد: {0}", "Not sent: {0}"], ["قالب «{0}» حذف شود؟", "Delete template “{0}”?"], ["{0} اکانت با پیشوند {1} ساخته شود؟", "Create {0} accounts with prefix {1}?"], ["تانل سالم است. IP خروجی: {0}", "The tunnel is healthy. Exit IP: {0}"], ["تانل حذف شد. اکانت‌های تبدیل‌شده به مستقیم: {0}", "Tunnel removed. Accounts converted to Direct: {0}"], ["اتصال به {0}:{1} با رمز و نصب کلید", "Connecting to {0}:{1} with the password and installing the key"], ["اتصال SSH برقرار نشد: {0}", "SSH connection failed: {0}"], ["ورود با کلید ناموفق: {0}", "Key login failed: {0}"], ["تداخل پورت روی این سرور رفع شد: {0}", "Port conflicts on this server were fixed: {0}"], ["تانل بالا نیامد: {0}", "The tunnel did not come up: {0}"], ["IP خروجی تانل: {0}", "Tunnel exit IP: {0}"]], HT={"tnNote": "The password is only used to install an SSH key and is not stored; after that the link uses the key.<br>⚠️ If you prefer not to type the server's password into the web page, run this in a terminal on this server:<br><code dir=\"ltr\">sshplus-tunnel-setup IP_SERVER [PORT] [USER]</code>", "biNote": "When creating an account the admin has two choices, <bdi dir=\"ltr\"><b>In</b></bdi> and <bdi dir=\"ltr\"><b>Out</b></bdi>: <bdi dir=\"ltr\"><b>In</b></bdi> is which server's IP the user connects to and <bdi dir=\"ltr\"><b>Out</b></bdi> is which server's IP the user reaches the internet with. All four combinations (<span dir=\"ltr\">1→1</span>, <span dir=\"ltr\">1→2</span>, <span dir=\"ltr\">2→1</span>, <span dir=\"ltr\">2→2</span>) are active and UDPGW (games/calls) works on all of them. No separate mode needs to be configured.", "how": "<bdi dir=\"ltr\"><b>In</b></bdi> is the server whose IP the user connects to and <bdi dir=\"ltr\"><b>Out</b></bdi> is the server whose IP is seen on the internet. “Server 1” is this server and “Server 2” is the tunnel server.<br>\n    1) When <bdi dir=\"ltr\"><b>Out</b></bdi> is “Server 2”, the traffic goes through the tunnel. This account works on the <b>SSH (OpenSSH)</b> ports and the <b>tunnel Dropbear</b> ports; the normal Dropbear ports are only for accounts whose <bdi dir=\"ltr\"><b>Out</b></bdi> is “Server 1”. Ports can be changed in the Settings tab.<br>\n    2) When <bdi dir=\"ltr\"><b>In</b></bdi> is “Server 2”, this server's ports are opened on server 2 and forwarded through the tunnel to this server. Port 22 and any port server 2 itself listens on are never touched, so admin access to both servers and to the panel always stays open. The firewall of server 2 must allow these ports and the real IP of the user is not visible on this server.<br>\n    3) If the tunnel goes down, every path that goes through it is <b>blocked</b> (instead of leaking out through the direct IP). It reconnects automatically.<br>\n    4) UDPGW (games/calls) works on all four combinations. When <bdi dir=\"ltr\"><b>Out</b></bdi> is “Server 2” it goes through the tunnel. The client keeps using <span dir=\"ltr\">127.0.0.1:7300</span>.<br>\n    5) The tunnel runs over SSH (TCP); for better speed keep BBR on for both servers.", "tgNote": "First create a bot in Telegram with @BotFather and paste the token here; then send <span dir=\"ltr\">/start</span> to the bot and press “Find Chat ID”. If Telegram cannot be reached from this server, the panel automatically sends through the tunnel.", "tgCmd": "Bot commands (only from the configured Chat ID): <span dir=\"ltr\">/status /users /online /backup</span>", "tlsNote": "SSH is wrapped inside a TLS connection, for apps or networks that want TLS/SNI.<br>• A “Normal only” account cannot log in on a TLS port, and a “TLS only” account cannot log in on the plain Dropbear ports.<br>• A “TLS only” account is also refused on the OpenSSH ports (such as 22); “Normal only” and “Both” accounts can log in there.<br>• Tunnel accounts have their own TLS port (they exit through the tunnel).<br>• The <span dir=\"ltr\">ssh://</span> link format for TLS is not standardised; if your app does not accept it, enter the address, port and SNI by hand.", "tlsShared": "This same certificate and domain are also used for the panel's own HTTPS; nothing else needs to be set up elsewhere."};
const FAre=/[؀-ۿ]/, nrm=s=>String(s).replace(/\s+/g," ").trim(), ATTRS=["placeholder","title","aria-label"];
const PATRE=ENP.map(p=>new RegExp("^"+nrm(p[0]).split(/(\{\d+\})/).map(x=>/^\{\d+\}$/.test(x)?"(.+?)":x.replace(/[.*+?^$()|[\]\\]/g,"\\$&")).join("")+"$","s"));
function tr(s){
  const k=nrm(s); if(!FAre.test(k)) return null;
  const r=EN[k]; if(r!==undefined) return r;
  for(let i=0;i<PATRE.length;i++){const m=k.match(PATRE[i]); if(m) return ENP[i][1].replace(/\{(\d+)\}/g,(_,j)=>m[+j+1])}
  return null;
}
const inTH=n=>{for(let e=n.parentElement;e;e=e.parentElement){if(e.dataset&&e.dataset.th)return true}return false};
function trText(n){
  const v=n.nodeValue; if(!FAre.test(v)) return; const e=tr(v); if(e===null) return;
  n.__fa=v; n.__en=v.match(/^\s*/)[0]+e+v.match(/\s*$/)[0]; n.nodeValue=n.__en;
}
function trEl(el){ATTRS.forEach(a=>{const v=el.getAttribute(a); if(v&&FAre.test(v)){const e=tr(v); if(e!==null){el["__fa_"+a]=v; el.setAttribute(a,e)}}})}
function trTree(root){
  if(root.nodeType===3){ if(!inTH(root)) trText(root); return }
  if(root.nodeType!==1||/^(SCRIPT|STYLE)$/.test(root.tagName)) return;
  if(root.dataset&&root.dataset.th&&HT[root.dataset.th]!==undefined){ if(root.__fa===undefined) root.__fa=root.innerHTML; root.innerHTML=HT[root.dataset.th]; return }
  trEl(root); Array.from(root.childNodes).forEach(trTree);
}
function revert(){
  document.querySelectorAll("[data-th]").forEach(el=>{if(el.__fa!==undefined){el.innerHTML=el.__fa; el.__fa=undefined}});
  const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT); let n;
  while((n=w.nextNode())){if(n.__fa!==undefined&&n.nodeValue===n.__en) n.nodeValue=n.__fa; n.__fa=undefined}
  document.querySelectorAll("*").forEach(el=>ATTRS.forEach(a=>{if(el["__fa_"+a]!==undefined){el.setAttribute(a,el["__fa_"+a]); el["__fa_"+a]=undefined}}));
}
const MOopt={childList:true,subtree:true,characterData:true,attributes:true,attributeFilter:ATTRS};
const MO=new MutationObserver(ms=>{
  if(LANG!=="en") return; MO.disconnect();
  try{ms.forEach(m=>{
    if(m.type==="childList") m.addedNodes.forEach(trTree);
    else if(m.type==="characterData"){const n=m.target; if(n.nodeValue!==n.__en&&!inTH(n)){n.__fa=undefined; trText(n)}}
    else if(m.type==="attributes") trEl(m.target);
  })}finally{MO.observe(document.body,MOopt)}
});
const _al=window.alert.bind(window), _cf=window.confirm.bind(window), _pr=window.prompt.bind(window);
const trMsg=m=>{if(LANG!=="en") return m; const e=tr(String(m)); return e===null?m:e};
window.alert=m=>_al(trMsg(m)); window.confirm=m=>_cf(trMsg(m)); window.prompt=(m,d)=>_pr(trMsg(m),d);
function setLang(l,init){
  LANG=l; try{localStorage.setItem("lang",l)}catch(e){}
  const h=document.documentElement; h.lang=l; h.dir=l==="en"?"ltr":"rtl";
  MO.disconnect();
  if(l==="en"){trTree(document.body); MO.observe(document.body,MOopt)} else revert();
  document.querySelectorAll(".langBtn").forEach(b=>b.textContent=l==="en"?"FA":"EN");
  if(!init&&tok&&$("lBox").classList.contains("hid")){
    load(1); if(!$("secT").classList.contains("hid")) loadTun(); if(!$("secL").classList.contains("hid")) loadTls(true); if(!$("secH").classList.contains("hid")){loadHist();loadNet();loadUdp()} if(!$("secN").classList.contains("hid")) loadSnell(); if(!$("secW").classList.contains("hid")) loadAwg(); if(!$("secR").classList.contains("hid")) loadRl(); if(!$("secS").classList.contains("hid")){loadCert();loadTg()}
  }
}
function toggleLang(){setLang(LANG==="en"?"fa":"en")}
const esc=s=>String(s==null?"":s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
let tnCfg={};
function lsGet(k){try{return localStorage.getItem(k)}catch(e){return null}}      // storage can be blocked (private mode, site data off, in-app browsers): the panel must still work for the session
function lsSet(k,v){try{localStorage.setItem(k,v)}catch(e){}}
function lsDel(k){try{localStorage.removeItem(k)}catch(e){}}
let stLast={}, tok=lsGet("tok")||"", ul=[], pCfg={ssh:22,ssh2:0,db:[]}, bv={}, bbrOn=false, lastSig="", tlsB={}, tlsS={};
function swTab(t){
  const T={c:"secC",k:"secK",u:"secU",t:"secT",l:"secL",h:"secH",n:"secN",w:"secW",g:"secG",y:"secY",r:"secR",m:"secM",s:"secS"}, B={c:"bTabC",k:"bTabK",u:"bTabU",t:"bTabT",l:"bTabL",h:"bTabH",n:"bTabN",w:"bTabW",g:"bTabG",y:"bTabY",r:"bTabR",m:"bTabM",s:"bTabS"};
  Object.keys(T).forEach(k=>{$(T[k]).classList.toggle("hid",k!==t); $(B[k]).classList.toggle("act",k===t)});
  if(t==="t") loadTun();
  if(t==="l") loadTls(true);
  if(t==="h"){loadHist();loadNet();loadUdp()}
  if(t==="n") loadSnell();
  if(t==="w") loadAwg();
  if(t==="g") loadWgu();
  if(t==="y") loadHy();
  if(t==="r") loadRl();
  if(t==="m") loadMtp();
  if(t==="k") loadCk();
  if(t==="s"){loadCert();loadTg()}
}
function srvName(v){return v==="B"?"S2":"S1"}
function revMap(){const m={};(tnCfg.rev_map||[]).forEach(r=>{m[r.a]=r.b});return m}
function routeBadge(x){
  const inH=x.en==="B"?(tnCfg.host||"S2"):location.hostname, outH=x.tm==="tunnel"?(tnCfg.exit||tnCfg.host||"S2"):location.hostname;
  return `<span class="bdg ${(x.en==="B"||x.tm==="tunnel")?"wn":"ok"}" title="In: ${esc(inH)} | Out: ${esc(outH)}">${srvName(x.en)} → ${srvName(x.tm==="tunnel"?"B":"A")}</span>`+cxBadge(x);
}
function cxBadge(x){
  const c=x.cx||"both", t=c==="game"?L("اکانت Game (پورت جدا)","Game account (own port)"):c==="all"?L("معمولی + TLS + Game","Normal + TLS + Game"):c==="tls"?L("فقط TLS","TLS only"):(c==="normal"?L("فقط معمولی","Normal only"):L("معمولی + TLS","Normal + TLS"));
  return ` <span class="bdg ${c==="both"?"ok":"wn"}" title="${esc(t)}">${c==="game"?"🎮 Game":c==="all"?"N+TLS+🎮":c==="tls"?"TLS":(c==="normal"?"Normal":"N+TLS")}</span>`;
}
function cxRules(p){
  // a game account is direct-only: "Out = server 2" and "game" exclude each other
  const ex=$(p+"ex"), cx=$(p+"cx"), gm=cx.value==="game"||cx.value==="all";
  [...cx.options].filter(o=>o.value==="game"||o.value==="all").forEach(o=>o.disabled=ex.value==="B"); if(gm&&ex.value==="B") ex.value="A";
  if(ex.options[1]) ex.options[1].disabled=!tnCfg.conf||gm;
}
function cxHint(en,cx){
  const w=[];
  if(cx==="game"){
    const g=(pCfg.gdb||[]).join(", ");
    w.push(g?L("🎮 این اکانت فقط روی پورت Game Dropbear وصل می‌شود ("+g+"). پورت جدا فقط وقتی کمک می‌کند که کلاینت ترافیک بازی را با اتصال SSH جدا بفرستد؛ ترافیک UDP بازی داخل UDPGW و یک جریان TCP می‌رود و افت بسته می‌تواند آن را کند کند. پیشنهاد: کاربر همزمان ۲.","🎮 This account connects only on the game Dropbear port ("+g+"). A separate port only helps if the client sends game traffic over a separate SSH connection; UDP game traffic rides UDPGW inside one TCP stream, so packet loss can still slow it. Suggested concurrent users: 2."):L("⚠️ هیچ پورت Game Dropbear تنظیم نشده (تنظیمات سرور > پورت‌ها).","⚠️ No game Dropbear port is set (Server settings > Ports)."));
    return w.join("<br>");
  } if(cx==="all"&&!(pCfg.gdb||[]).length) w.push(L("⚠️ پورت Game Dropbear تنظیم نشده (تنظیمات سرور > پورت‌ها).","⚠️ No game Dropbear port is set (Server settings > ports)."));
  if(cx!=="normal"&&!tlsB.on) w.push(L("⚠️ SSH روی TLS هنوز روشن نیست (تب «TLS و دامنه»)؛ تا آن موقع اکانت «فقط TLS» جایی وارد نمی‌شود.","⚠️ SSH over TLS is not switched on yet (TLS & Domain tab); until then a TLS-only account cannot log in on a Dropbear port."));
  return w.join("<br>");
}
function fillSrv(){
  ["nen","nex","een","eex","bu_en","bu_ex","snEex","awEex","rlEex","snEen","awEen","rlEen"].forEach(id=>{
    const o=$(id).options; o[0].text="سرور ۱"; o[0].title=location.hostname;
    o[1].text=tnCfg.conf?"سرور ۲":"سرور ۲ (تانل نصب نیست)"; o[1].title=tnCfg.host||""; o[1].disabled=!tnCfg.conf;
    if(!tnCfg.conf&&$(id).value==="B") $(id).value="A";
  });
}
function fillPorts(cn,ce){
  const sk=tnCfg.rev_skipped||[];
  cxRules("n"); cxRules("e");
  if(($("ncx").value==="game"||$("ncx").value==="all")&&+$("nl").value<2) $("nl").value=2;

  const mk=(en,ex,cx)=>{
    if(cx==="game"){const g=pCfg.gdb||[]; if(en==="B"){const mp=revMap(); return portOpts([],g.map(p=>mp[p]).filter(Boolean),[])} return portOpts([],g,[])}
    let db=(ex==="B"?(pCfg.tdb||[]):(pCfg.db||[]));
    if(cx==="all") db=db.concat((pCfg.gdb||[]).filter(p=>!db.includes(p)));        // normal ports + the game port
    const tl0=(cx!=="normal"&&tlsB.on)?(ex==="B"?(tlsB.tports||[]):(tlsB.ports||[])):[];
    if(en==="B"){const mp=revMap(), s2=(pCfg.ssh2&&pCfg.ssh2!=22)?[pCfg.ssh2]:[], tl2=tl0.map(p=>mp[p]).filter(Boolean), only2=cx==="tls"&&tl2.length>0; return portOpts(only2?[]:s2.map(p=>mp[p]).filter(Boolean),only2?[]:db.map(p=>mp[p]).filter(Boolean),tl2)}
    const tl=tl0, only=cx==="tls"&&tl.length>0;
    return portOpts(only?[]:((pCfg.ssh_all&&pCfg.ssh_all.length)?pCfg.ssh_all:[22]),only?[]:db,tl);
  };
  const n=cn!==undefined?cn:$("npt").value, e=ce!==undefined?ce:$("ept").value;
  $("npt").innerHTML=mk($("nen").value,$("nex").value,$("ncx").value); $("ept").innerHTML=mk($("een").value,$("eex").value,$("ecx").value);
  $("nCx").innerHTML=cxHint($("nen").value,$("ncx").value); $("eCx").innerHTML=cxHint($("een").value,$("ecx").value);
  if([...$("npt").options].some(o=>o.value===n)) $("npt").value=n;
  if([...$("ept").options].some(o=>o.value===e)) $("ept").value=e;
  const ip=v=>v==="B"?(tnCfg.host||"سرور ۲"):location.hostname, xp=v=>v==="B"?(tnCfg.exit||tnCfg.host||"سرور ۲"):location.hostname;
  const hint=(en,ex)=>L(`کاربر به <b dir="ltr">${esc(ip(en))}</b> وصل می‌شود و با IP <b dir="ltr">${esc(xp(ex))}</b> به اینترنت می‌رسد.`,`The user connects to <b dir="ltr">${esc(ip(en))}</b> and reaches the internet with the IP <b dir="ltr">${esc(xp(ex))}</b>.`);
  $("nHint").innerHTML=hint($("nen").value,$("nex").value); $("eHint").innerHTML=hint($("een").value,$("eex").value);
}
async function api(u,m="GET",b=null){
  const o={method:m,headers:{"Authorization":"Bearer "+tok}};
  if(b){o.headers["Content-Type"]="application/json";o.body=JSON.stringify(b)}
  const r=await fetch(u,o);
  if(r.status===401){lsDel("tok");$("lBox").classList.remove("hid");throw new Error("401")}
  if(r.status===403){const e=await r.clone().json().catch(()=>({})); if(e.err===3){alert(L("آدرس شما در لیست آدرس‌های مجاز پنل نیست.","Your address is not in the panel's allowed list."));throw new Error("403")}}
  const j=await r.json().catch(()=>({}));
  if(r.status===403&&j.err==="must_change"){showFp();throw new Error("must_change")}
  return j;
}
function showFp(){$("fpBox").classList.remove("hid")}
async function saveFp(){
  const a=$("fp1").value, b=$("fp2").value;
  if(a.length<8||a==="admin"){alert("رمز باید حداقل ۸ کاراکتر و غیر از admin باشد");return}
  if(a!==b){alert("تکرار رمز یکسان نیست");return}
  const r=await fetch("/api/admin",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+tok},body:JSON.stringify({p:a})});
  const j=await r.json();
  if(j.ok){tok=j.tok;lsSet("tok",tok);$("fpBox").classList.add("hid");$("fp1").value="";$("fp2").value="";$("lp").value="";load(1);loadTpl().catch(()=>{})}else alert(j.msg||"Error");
}
async function login(){
  // every outcome is shown inside the login box (not only in a pop-up that a browser or extension may suppress), and a request that never gets an answer ends after 15 s
  const E=$("lErr"), B=$("lBtn"), say=(fa,en)=>{E.innerText=L(fa,en)}, done=()=>{B.disabled=false};
  E.innerText=""; B.disabled=true; const lbl=B.innerText; B.innerText="…";
  const ac=new AbortController(), to=setTimeout(()=>ac.abort(),15000); let r,j;
  try{r=await fetch("/api/login",{method:"POST",signal:ac.signal,headers:{"Content-Type":"application/json"},body:JSON.stringify({u:$("lu").value.trim(),p:$("lp").value.trim()})})}
  catch(e){clearTimeout(to);B.innerText=lbl;done();
    const ab=e&&e.name==="AbortError", det=" ["+(e&&e.name||"Error")+": "+((e&&e.message)||"")+" · "+location.protocol+"//"+location.host+"]";
    say(ab?"پنل ۱۵ ثانیه جواب نداد: درخواست ورود در مسیر شبکه (فیلتر، پروکسی یا فایروال) گم می‌شود. با آدرس IP امتحان کن."+det:"اتصال به پنل برقرار نشد (شبکه، فیلترینگ یا DNS). اگر فقط با دامنه این‌طور است، با آدرس IP امتحان کن."+det,
        ab?"The panel gave no answer for 15 s: the login request is being lost on the network path (filter, proxy or firewall). Try the IP address."+det:"Could not reach the panel (network, filtering or DNS). If this only happens with the domain name, try the IP address."+det);
    // second probe: does a plain GET still reach the panel? tells "everything is cut" from "only the login POST is cut"
    try{const a2=new AbortController(), t2=setTimeout(()=>a2.abort(),8000); const g=await fetch("/?probe="+Date.now(),{signal:a2.signal,cache:"no-store"}); clearTimeout(t2);
      E.innerText+=L("\n۱) GET به همین آدرس جواب می‌دهد (HTTP "+g.status+") ولی POST ورود قطع می‌شود: فیلتر/پروکسی روی درخواست POST یا اتصال قبلی نیمه‌باز بوده؛ صفحه را با Ctrl+F5 دوباره باز کن و اگر ماند، با IP وارد شو.","\nA plain GET to this address works (HTTP "+g.status+") but the login POST is cut: a filter/proxy on POST requests, or a stale connection. Reload with Ctrl+F5; if it stays, use the IP.")}
    catch(e2){E.innerText+=L("\nحتی GET هم به این آدرس نمی‌رسد: دامنه/گواهی یا مسیر شبکه تا پنل مشکل دارد (با دامنه SNI فیلتر می‌شود یا DNS به IP دیگری می‌رود).","\nEven a plain GET does not reach this address: the domain, its certificate or the network path is the problem (the domain may be filtered by SNI, or DNS points elsewhere).")}
    return}
  clearTimeout(to); B.innerText=lbl; done();
  if(r.status===429){say("تلاش‌های ناموفق زیاد؛ ۵ دقیقه صبر کنید","Too many failed attempts: wait 5 minutes");return}
  if(r.status===403){say("آدرس شما در لیست آدرس‌های مجاز پنل نیست.","Your address is not in the panel's allowed list.");return}
  try{j=await r.json()}catch(e){say("پاسخ نامعتبر از سرور (HTTP "+r.status+"): احتمالاً یک پروکسی، فایروال یا Cloudflare بین تو و پنل است.","Invalid answer from the server (HTTP "+r.status+"): a proxy, firewall or Cloudflare is probably between you and the panel.");return}
  if(j.tok){tok=j.tok;lsSet("tok",tok);$("lBox").classList.add("hid");if(j.chg)showFp();else{load(1);loadTpl().catch(()=>{})}}else say("نام کاربری یا رمز عبور اشتباه است","Wrong username or password");
}
function portOpts(sp,db,tl){
  let o='<option value="All">همه پورت‌ها</option>';
  sp.forEach(p=>o+=`<option value="SSH:${p}">SSH: ${p}</option>`);
  db.forEach(p=>o+=`<option value="Dropbear:${p}">Dropbear: ${p}</option>`);
  (tl||[]).forEach(p=>o+=`<option value="TLS:${p}">TLS: ${p}</option>`);
  return o;
}
async function load(force){
  let d; try{d=await api("/api/overview")}catch(e){return}
  ul=d.users||[]; pCfg=d.ports||pCfg; bv=d.bv||{}; const bb=d.bbr||{};
  bbrOn=!!bb.on;
  const sp=(pCfg.ssh_all&&pCfg.ssh_all.length)?pCfg.ssh_all:[22];
  const db=pCfg.db||[];
  $("stU").innerText=d.st.on_tot+" / "+ul.length;
  const tn=d.tun||{}; tnCfg=tn; tlsB=d.tls||{}; fillSrv(); ovExtra(d);
  $("stTn").innerHTML=(tn.conf?(tn.up?`<span class="bdg ok">TUNNEL UP</span> <span style="font-size:.75rem;color:var(--mu)">${esc(tn.exit||"")}</span>`:`<span class="bdg er">TUNNEL DOWN</span>`):`<span class="bdg wn">OFF</span>`)
    +" "+(d.st.dbt?`<span class="bdg ok">DB-T (${(pCfg.tdb||[]).join(",")})</span>`:`<span class="bdg er">DB-T STOPPED</span>`);
  stLast=d.st;
  $("stDb").innerHTML=(d.st.db?`<span class="bdg ok">ACTIVE (${db.join(",")})</span>`:`<span class="bdg er">STOPPED</span>`)+(d.st.dbg===null||d.st.dbg===undefined?"":` <span class="bdg ${d.st.dbg?"ok":"er"}">GAME (${(pCfg.gdb||[]).join(",")})</span>`)+` <span class="bdg ${d.st.ssh?"ok":"er"}">OpenSSH</span>`+(tlsB.on?" "+(tlsB.up?`<span class="bdg ok">TLS (${(tlsB.ports||[]).concat(tlsB.tports||[]).join(",")})</span>`:`<span class="bdg er">TLS ✖</span>`):"");
  $("stBv").innerHTML=(d.st.bvt?"":'<span class="bdg er">UDPGW-T ✖</span> ')+(d.st.bv?`<span class="bdg ok">UDPGW ${esc(bv.BIND_ADDR||"")}:${esc(bv.UDP_PORT||7300)}</span>`:`<span class="bdg er">STOPPED</span>`);
  $("stBbr").innerHTML=bbrOn?`<span class="bdg ok">BBR ON</span>`:`<span class="bdg wn">${esc(bb.cc||"?")}</span>`;
  $("stRes").innerText=`CPU:${d.st.cpu}% | RAM:${d.st.mem}% | ↓${d.st.rx}M ↑${d.st.tx}M`;
  $("pBan").innerText=`OpenSSH: ${sp.join(", ")} | Dropbear: ${db.join(", ")} | Tunnel-Dropbear: ${(pCfg.tdb||[]).join(", ")}${(pCfg.gdb||[]).length?" | Game-Dropbear: "+pCfg.gdb.join(", "):""} | UDPGW: 127.0.0.1:${bv.UDP_PORT||7300}`+(tlsB.on?` | TLS: ${(tlsB.ports||[]).join(", ")} / ${(tlsB.tports||[]).join(", ")}`:"");
  $("bbrCc").value=bb.cc||""; $("bbrQd").value=bb.qdisc||"";
  $("bbrSt").innerHTML=bbrOn?`<span class="bdg ok">فعال</span>`:(bb.avail?`<span class="bdg wn">غیرفعال</span>`:`<span class="bdg er">کرنل پشتیبانی نمی‌کند</span>`);
  $("bbrBtn").innerText=bbrOn?"⛔ خاموش کردن BBR":"🚀 روشن کردن BBR";
  $("bbrBtn").className="btn "+(bbrOn?"btn-e":"btn-o");
  const sig=sp.join(",")+"|"+db.join(",")+"|"+JSON.stringify(bv)+"|"+pCfg.ssh+"|"+pCfg.ssh2+"|"+(pCfg.tdb||[]).join(",");
  if(force||sig!==lastSig){
    lastSig=sig;
    const cn=$("npt").value, ce=$("ept").value;
    $("s1").value=pCfg.ssh||22; $("s2").value=pCfg.ssh2||0;
    for(let i=1;i<=6;i++) $("d"+i).value=db[i-1]||"";
    for(let i=1;i<=4;i++) $("td"+i).value=(pCfg.tdb||[])[i-1]||"";
    for(let i=1;i<=2;i++) $("gd"+i).value=(pCfg.gdb||[])[i-1]||"";
    $("bp").value=bv.UDP_PORT||7300; $("bm").value=bv.UDP_MTU||1500; $("bc").value=bv.MAX_CLIENTS||1000;
    $("bn").value=bv.MAX_CONN||64; $("bb").value=bv.BIND_ADDR||"127.0.0.1"; $("bs").value=bv.SEND_BUFFER===undefined?65536:bv.SEND_BUFFER;
    $("sshAll").innerText="پورت‌های فعال sshd: "+sp.join(", ")+" (پورت‌هایی که بیرون از پنل تعریف شده‌اند، مثل پورت اصلی شما، دست نمی‌خورند)";
    if(!$("au").value && document.activeElement!==$("au")) $("au").value=d.adm||"admin";
    fillPorts(cn,ce);
  }
  $("tb").innerHTML=ul.map(x=>`<tr>
    <td><b>${esc(x.u)}</b><div style="font-size:.75rem;color:var(--mu)">🔑 ${esc(x.pw||"***")}</div></td>
    <td>${routeBadge(x)}</td>
    <td><span class="bdg ok">${esc(x.pt)}</span></td>
    <td><b>${x.dev||0}</b> / ${x.lim}${x.on>(x.dev||0)?` <span style="font-size:.7rem;color:var(--mu)" title="${esc(L("تعداد اتصال‌ها","connections"))}">(${x.on} ${esc(L("اتصال","conn"))})</span>`:""}${Object.keys(x.ipc||{}).length?`<div dir="ltr" style="font-size:.7rem;color:var(--mu);max-width:170px;overflow-wrap:anywhere">${Object.entries(x.ipc).map(([ip,n])=>esc(ip)+(n>1?" ×"+n:"")).join(", ")}</div>`:""}${(x.drop||[]).length?`<div dir="ltr" style="font-size:.7rem;color:var(--er);max-width:170px;overflow-wrap:anywhere" title="${esc(L("بیش از حد مجاز بودند و قطع شدند","over the limit, cut"))}">✂ ${esc(L("ردشده","dropped"))}: ${esc(x.drop.join(", "))}</div>`:""}</td>
    <td><b>${esc(x.ugb)}</b> / ${x.q>0?x.q+" GB":"∞"}</td>
    <td>${esc(x.exp)}</td>
    <td><span class="bdg ${x.qfull||x.expd?'er':'ok'}">${x.qfull?'Quota Full':x.expd?'Expired':'Active'}</span></td>
    <td style="display:flex;gap:.3rem;flex-wrap:wrap">${acts("ssh",x.u)}</td></tr>`).join("");
}
function editU(u){
  const x=ul.find(i=>i.u===u); if(!x) return;
  $("eTit").innerText="ویرایش: "+x.u; $("eu").value=x.u; $("epw").value=x.pw||"";
  fillSrv(); $("een").value=x.en==="B"?"B":"A"; $("eex").value=x.tm==="tunnel"?"B":"A"; $("ecx").value=x.cx||"both"; fillPorts(undefined,x.pt);
  $("eq").value=x.q||0; $("el").value=x.lim||1; $("ed").value=""; $("erst").checked=false; $("eBox").classList.remove("hid");
}
async function saveUser(edit){
  const b=edit?{edit:1,u:$("eu").value,pw:$("epw").value,pt:$("ept").value,en:$("een").value,tm:$("eex").value==="B"?"tunnel":"direct",cx:$("ecx").value,q:$("eq").value,l:$("el").value,d:$("ed").value,rst:$("erst").checked}
              :{edit:0,u:$("nu").value,pw:$("npw").value,pt:$("npt").value,en:$("nen").value,tm:$("nex").value==="B"?"tunnel":"direct",cx:$("ncx").value,q:$("nq").value,l:$("nl").value,d:$("nd").value};
  if(!edit){
    const ps=ntSel(); if(!ps.length){alert(L("حداقل یک پروتکل را تیک بزن.","Tick at least one protocol."));return}
    const okL=[], bad=[]; const T={rl:"Reality",awg:"AmneziaWG",wgu:"WireGuard",hy2:"Hysteria 2",snell:"Snell",mtp:"MTProto",ssh:"SSH"};
    for(const p of ps){
      let r;
      if(p==="mtp") r=await api("/api/mtp/user","POST",{u:b.u,q:b.q,l:b.l,d:b.d});
      else if(p==="rl") r=await api("/api/reality/peer","POST",{u:b.u,q:b.q,l:b.l,d:b.d,tm:b.tm,en:b.en});
      else if(p==="awg") r=await api("/api/awg/peer","POST",{u:b.u,q:b.q,d:b.d,tm:b.tm,en:b.en});
      else if(p==="hy2") r=await api("/api/hy2/peer","POST",{u:b.u,q:b.q,d:b.d,tm:b.tm,en:b.en});
      else if(p==="wgu") r=await api("/api/wgu/peer","POST",{u:b.u,q:b.q,d:b.d,tm:b.tm,en:b.en});
      else if(p==="snell") r=await api("/api/snell/acct","POST",{u:b.u,q:b.q,l:b.l,d:b.d,key:$("nkey").value,tm:b.tm,en:b.en});
      else r=await api("/api/user/save","POST",b);
      if(r&&r.ok){okL.push(T[p]); if(p==="ssh"&&r.warn==="tls_off") bad.push("SSH: "+L("SSH روی TLS هنوز روشن نیست (تب «TLS و دامنه»).","SSH over TLS is not switched on yet (TLS & Domain tab)."))} else bad.push(T[p]+": "+((r&&r.msg)||"Error"));
    }
    if(okL.length){$("nu").value="";$("npw").value="";load(0);loadRl();loadAwg();loadWgu();loadHy();loadSnell();loadMtp()}
    alert((okL.length?L("ساخته شد: ","Created: ")+okL.join(" + ")+L("\nلینک‌ها در تب هر پروتکل است.","\nLinks are in each protocol's tab."):"")+(bad.length?"\n\n⚠ "+bad.join("\n⚠ "):"")); return}
  const r=await api("/api/user/save","POST",b);
  if(r.ok){$("eBox").classList.add("hid");$("nu").value="";$("npw").value="";load(0); if(r.warn==="tls_off") alert(L("حساب ذخیره شد، ولی SSH روی TLS هنوز روشن نیست (تب «TLS و دامنه»).","Account saved, but SSH over TLS is not switched on yet (TLS & Domain tab)."))}else alert(r.msg||"Error");
}
async function delU(u){if(confirm("Delete "+u+"?")){await api("/api/user/del","POST",{u});load(0)}}
async function savePorts(){
  const r=await api("/api/ports","POST",{ssh:$("s1").value,ssh2:$("s2").value,db:[1,2,3,4,5,6].map(i=>$("d"+i).value),tdb:[1,2,3,4].map(i=>$("td"+i).value),gdb:[1,2].map(i=>$("gd"+i).value)});
  if(!r.ok){alert(r.msg||"Error");return}
  alert(L("پورت‌ها ذخیره شد","Ports saved")+(r.dropped&&r.dropped.length?L("\nنادیده گرفته شد (تکراری/رزرو): ","\nIgnored (duplicate/reserved): ")+r.dropped.join(", "):""));
  load(1);
}
async function saveBv(){
  const r=await api("/api/badvpn","POST",{p:$("bp").value,m:$("bm").value,c:$("bc").value,n:$("bn").value,b:$("bb").value,s:$("bs").value});
  alert(r.ok?"BadVPN به‌روز شد":(r.msg||"Error")); load(1);
}
async function toggleBbr(){
  const r=await api("/api/bbr","POST",{on:!bbrOn});
  if(!r.ok) alert(r.msg||"Error"); load(1);
}
async function saveAdm(){
  const u=$("au").value.trim(), p=$("ap").value.trim();
  if(!u&&!p){alert("نام کاربری یا رمز جدید را وارد کنید");return}
  const r=await api("/api/admin","POST",{u,p});
  if(r.ok){tok=r.tok;lsSet("tok",tok);$("au").value=r.u;$("ap").value="";$("lu").value=r.u;$("lp").value=r.p;alert("مشخصات ورود تغییر کرد")}
  else alert(r.msg||"Error");
}
// ---- the same five actions for every protocol: QR, copy link, download, edit, delete (+ the protocol's own "listen" test)
const PROTO={ssh:{edit:"editU",del:"delU"},rl:{edit:"rlEdit",del:"rlDel",cap:"rlCap",dl:"rlDl"},snell:{edit:"snellEdit",del:"snellDel",cap:"snellCap",dl:"snellDl"},
  awg:{edit:"awgEdit",del:"awgDel",cap:"awgCap",dl:"awgDl"},wgu:{edit:"wguEdit",del:"wguDel",dl:"wguDl",cap:"wguCap"},hy2:{edit:"hyEdit",del:"hyDel",dl:"hyDl",cap:"hyCap"},mtp:{edit:"mtpEdit",del:"mtpDel"}};
function acts(p,u){
  const b=(fn,t,txt,cls)=>`<button class="btn btn-s${cls?" "+cls:""}" data-p="${p}" data-u="${esc(u)}" onclick="${fn}(this.dataset.p,this.dataset.u)" title="${esc(t)}">${txt}</button>`;
  const c=PROTO[p].cap?`<button class="btn btn-s" data-u="${esc(u)}" onclick="${PROTO[p].cap}(this.dataset.u)" title="${esc(L("۱۰ ثانیه گوش می‌دهد؛ همان لحظه در کلاینت وصل شو","Listens for 10 s; connect in the client meanwhile"))}">🔍</button> `:"";
  return c+b("pQr",L("QR کد","QR code"),"▦")+" "+b("pCopy",L("کپی لینک","Copy link"),"📋")+" "+b("pDl",L("دانلود فایل","Download file"),"⬇")+" "+b("pEdit",L("ویرایش","Edit"),"✎","btn-o")+" "+b("pDel",L("حذف اکانت","Delete account"),"✕","btn-d");
}
function pEdit(p,u){window[PROTO[p].edit](u)}
function pDel(p,u){window[PROTO[p].del](u)}
async function pFetch(url){const r=await fetch(url,{headers:{"Authorization":"Bearer "+tok}}); if(!r.ok) throw new Error(r.status); return (await r.text()).trim()}
async function pLink(p,u){
  // the link a client imports: ssh = subscription link, rl / hy2 = the account URI, snell = the Surge line, mtp = tg:// link, awg / wgu = the CK Client link of the account
  if(p==="ssh"){const x=ul.find(i=>i.u===u); if(!x||!x.st) throw new Error(L("لینک هنوز ساخته نشده؛ چند ثانیه بعد دوباره امتحان کن","The link is not ready yet; try again in a few seconds")); return location.origin+"/s/"+x.st}
  if(p==="rl") return pFetch("/api/reality/file?u="+encodeURIComponent(u)+"&fmt=link");
  if(p==="hy2") return pFetch("/api/hy2/file?u="+encodeURIComponent(u)+"&fmt=link");
  if(p==="snell"){const a=(window._snellAccts||[]).find(x=>x.u===u); if(!a||!a.line) throw new Error(L("لینک وقتی ساخته می‌شود که سرویس روشن باشد.","The link is available once the service is running.")); return a.line}
  if(p==="mtp"){const a=(window._mtUsers||[]).find(x=>x.u===u); if(!a||!a.link) throw new Error(L("لینک وقتی ساخته می‌شود که سرویس روشن باشد.","The link is available once the service is running.")); return a.link}
  const r=await api("/api/bundle","POST",{name:(p==="wgu"?"WG-":"AWG-")+u,items:[{t:p,u}]}); if(!r.ok) throw new Error(r.msg||"Error");
  return location.origin+"/s/"+r.tok
}
async function pQrText(p,u){                              // what the QR holds: WireGuard / AmneziaWG apps scan the whole config, the others the link
  if(p==="awg"||p==="wgu") return pFetch("/api/"+p+"/file?u="+encodeURIComponent(u)+"&fmt=conf");
  return pLink(p,u)
}
async function pCopy(p,u){
  try{const t=await pLink(p,u); copyText(t)}catch(e){alert(e.message||"Error")}
}
async function pQr(p,u){
  let t; try{t=await pQrText(p,u)}catch(e){alert(e.message||"Error");return}
  if(p==="ssh"){subU(u);return}
  $("lkTit").innerText=u; $("lkLink").value=(p==="awg"||p==="wgu")?await pLink(p,u).catch(()=>t):t; $("lkQr").innerHTML="⏳"; $("lkBox").classList.remove("hid");
  try{const r=await fetch("/api/qrtext",{method:"POST",headers:{"Authorization":"Bearer "+tok,"Content-Type":"application/json"},body:JSON.stringify({text:t})}), x=await r.text();
    $("lkQr").innerHTML=x.indexOf("<svg")>=0?x:"<div style='color:#555;font-size:.8rem'>"+esc(L("QR در دسترس نیست","QR is not available"))+"</div>"}catch(e){$("lkQr").innerHTML=""}
  const sv=$("lkQr").querySelector("svg"); if(sv){sv.setAttribute("width","100%");sv.removeAttribute("height")}
}
function dlText(t,nm){const bl=new Blob([t],{type:"text/plain"}), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)}
async function pDl(p,u){
  if(p==="ssh"){dlText(sshInfo(u),"ck-ssh-"+u+".txt");return}
  if(p==="mtp"){try{dlText(await pLink(p,u)+"\n","ck-mtproto-"+u+".txt")}catch(e){alert(e.message||"Error")} return}
  window[PROTO[p].dl](u)
}
function copyU(u){const t=sshInfo(u); if(t) copyText(t)}
function sshInfo(u){
  const x=ul.find(i=>i.u===u); if(!x) return "";
  const out=x.tm==="tunnel", inB=x.en==="B", sk=tnCfg.rev_skipped||[];
  const host=inB?(tnCfg.host||"?"):location.hostname;
  const exitIp=out?(tnCfg.exit||tnCfg.host||"server 2"):location.hostname;
  let ssh=pCfg.ssh_all||[22], dbl=out?(pCfg.tdb||[]):(pCfg.db||[]);
  if(inB){const mp=revMap(); ssh=((pCfg.ssh2&&pCfg.ssh2!=22)?[pCfg.ssh2]:[]).map(p=>mp[p]).filter(Boolean); dbl=dbl.map(p=>mp[p]).filter(Boolean)}
  const cx=x.cx||"both"; let tp=(cx!=="normal"&&tlsB.on)?(out?tlsB.tports:tlsB.ports)||[]:[];
  if(inB){const mp=revMap(); tp=tp.map(p=>mp[p]).filter(Boolean)}
  const useTls=tp.length>0;
  if(useTls&&cx==="tls"){ssh=[]; dbl=[]}
  const tlsTxt=useTls?`\nTLS Ports: ${tp.join(", ")}${tlsB.dom?"\nSNI / TLS Host: "+tlsB.dom:""}`:"";
  const t=`Host/IP: ${host}\nIn: ${inB?"Server 2":"Server 1"} | Out: ${out?"Server 2":"Server 1"} (exit IP: ${exitIp})\nSSH Ports: ${ssh.join(", ")||"-"}\nDropbear Ports: ${dbl.join(", ")||"-"}${tlsTxt}\nUser: ${x.u}\nPass: ${x.pw}\nLimit: ${x.lim}\nQuota: ${x.q>0?x.q+" GB":"Unlimited"}\nUDPGW: 127.0.0.1:${bv.UDP_PORT||7300}`;
  return t;
}
async function loadTun(){
  let d; try{d=await api("/api/tunnel")}catch(e){return}
  const sp=d.setup||{steps:[]}; const run=!!sp.run;
  $("tnStat").innerHTML=!d.conf?'<span class="bdg wn">تانل نصب نشده</span>':(d.up?'<span class="bdg ok">🟢 متصل</span>':'<span class="bdg er">🔴 قطع / در حال اتصال</span>');
  $("tnInfo").innerHTML=d.conf?L(`سرور خروجی: <b dir="ltr">${esc(d.user)}@${esc(d.host)}:${esc(d.port)}</b><br>نوع تانل: <b dir="ltr">${d.mode==="wg"?"WireGuard":"SSH"}</b><br>IP خروجی: <b dir="ltr">${esc(d.exit||"—")}</b><br>پورت‌های Dropbear تانل: <b dir="ltr">${esc((d.tdb||[]).join(", ")||"—")}</b><br>اکانت‌های تانل: <b>${(d.users||[]).length}</b>`,`Exit server: <b dir="ltr">${esc(d.user)}@${esc(d.host)}:${esc(d.port)}</b><br>Tunnel type: <b dir="ltr">${d.mode==="wg"?"WireGuard":"SSH"}</b><br>Exit IP: <b dir="ltr">${esc(d.exit||"—")}</b><br>Tunnel Dropbear ports: <b dir="ltr">${esc((d.tdb||[]).join(", ")||"—")}</b><br>Tunnel accounts: <b>${(d.users||[]).length}</b>`):"هنوز تانلی تنظیم نشده. فرم کناری را پر کن.";
  $("tnBtns").classList.toggle("hid",!d.conf);
  if(d.conf&&!$("tnMode").dataset.set){$("tnMode").value=d.mode==="wg"?"wg":"ssh"; $("tnMode").dataset.set="1"}
  tnModeUi();
  $("tnBiBox").classList.toggle("hid",!d.conf);
  $("tnPortBox").classList.toggle("hid",!d.conf);
  if(d.conf){
    const kind=p=>(pCfg.tdb||[]).includes(p)?"Dropbear تانل":((pCfg.db||[]).includes(p)?"Dropbear":(((tlsB.ports||[]).concat(tlsB.tports||[])).includes(p)?"TLS":"SSH دوم"));
    const rows=(d.rev_map||[]).map(r=>`<tr><td dir="ltr">${r.a}</td><td>${kind(r.a)}</td><td dir="ltr">${r.b}</td><td>${r.a===r.b?'<span class="bdg ok">هم‌شماره</span>':'<span class="bdg wn">جابه‌جا شد (مشغول بود)</span>'}</td></tr>`)
      .concat((d.rev_skipped||[]).map(p=>`<tr><td dir="ltr">${p}</td><td>${kind(p)}</td><td>—</td><td><span class="bdg er">منتشر نشد</span></td></tr>`)).join("");
    $("tnPorts").innerHTML=`<table><thead><tr><th>پورت سرور ۱</th><th>نوع</th><th>پورت روی سرور ۲</th><th>وضعیت</th></tr></thead><tbody>${rows||'<tr><td colspan="4" style="color:var(--mu)">هنوز پورتی منتشر نشده</td></tr>'}</tbody></table>`;
  }
  if(d.conf){
    const me=location.hostname;
    $("tnBi").innerHTML=L(`<div>سرور ۱ (این سرور): <b dir="ltr">${esc(me)}</b> &nbsp;|&nbsp; سرور ۲: <b dir="ltr">${esc(d.host)}</b> <span style="color:var(--mu)">(IP خروجی: <span dir="ltr">${esc(d.exit||d.host)}</span>)</span></div>`,`<div>Server 1 (this server): <b dir="ltr">${esc(me)}</b> &nbsp;|&nbsp; Server 2: <b dir="ltr">${esc(d.host)}</b> <span style="color:var(--mu)">(exit IP: <span dir="ltr">${esc(d.exit||d.host)}</span>)</span></div>`)
      +L(`<div>پورت‌هایی که روی سرور ۲ به این سرور فوروارد شده‌اند: <b dir="ltr">${esc((d.rev_map||[]).map(r=>r.b).join(", ")||"—")}</b></div>`,`<div>Ports forwarded from server 2 to this server: <b dir="ltr">${esc((d.rev_map||[]).map(r=>r.b).join(", ")||"—")}</b></div>`)
      +((d.rev_skipped||[]).length?L(`<div style="color:var(--wn)">⚠️ این پورت‌ها روی سرور ۲ از قبل مشغول‌اند و فوروارد نشدند: <b dir="ltr">${esc(d.rev_skipped.join(", "))}</b></div>`,`<div style="color:var(--wn)">⚠️ These ports are already in use on server 2 and were not forwarded: <b dir="ltr">${esc(d.rev_skipped.join(", "))}</b></div>`):"");
  }
  $("tnGo").disabled=run; $("tnGo").innerText=run?"⏳ در حال نصب...":(d.conf?"♻️ نصب مجدد / تغییر سرور":"⚡ نصب و برقراری تانل");
  if(sp.steps.length){
    const ic={run:"⏳",ok:"✅",err:"❌",warn:"⚠️"}, cl={err:"var(--er)",warn:"var(--wn)"};
    $("tnLog").innerHTML=sp.steps.map(x=>`<div><span>${ic[x.s]||""}</span> <span>${esc(x.m)}</span>${x.d?`<div style="font-size:.78rem;padding-inline-start:1.5rem;color:${cl[x.s]||"var(--mu)"}">${esc(x.d)}</div>`:""}</div>`).join("")
      +(!run&&sp.ok===true?'<div style="color:var(--ok);margin-top:.5rem"><b>✔ تانل برقرار شد. در «ساخت کاربر» برای Out گزینه‌ی «سرور ۲» را انتخاب کن.</b></div>':"")
      +(!run&&sp.ok===false?'<div style="color:var(--er);margin-top:.5rem"><b>✖ نصب ناموفق بود؛ تغییری روی کاربران فعلی اعمال نشد.</b></div>':"");
  }
}
function tnModeUi(){
  $("tnModeNote").innerHTML=esc($("tnMode").value==="wg"
    ?L("WireGuard با UDP کار می‌کند و تانل SSH ترافیک TCP را داخل یک اتصال TCP می‌برد (در تأخیر یا افت بسته بسیار کند می‌شود). پورت UDP 51820 روی سرور مقصد باید باز باشد؛ اگر نصب شکست خورد «SSH» را انتخاب کن.","WireGuard uses UDP, while the SSH tunnel carries TCP inside a TCP connection (very slow with latency or packet loss). UDP port 51820 must be open on the exit server; if setup fails choose “SSH”.")
    :L("تانل SSH روی هر سروری کار می‌کند ولی چون TCP داخل TCP است در مسیرهای دور یا پرافت کند می‌شود.","The SSH tunnel works on any server but, being TCP inside TCP, becomes slow on long or lossy routes."));
}
async function tunSetup(){
  if(!$("tnH").value.trim()||!$("tnW").value){alert("IP و رمز سرور جدید را وارد کن");return}
  const r=await api("/api/tunnel/setup","POST",{host:$("tnH").value.trim(),port:$("tnP").value,user:$("tnU").value.trim(),pw:$("tnW").value,mode:$("tnMode").value});
  if(!r.ok){alert(r.msg||"Error");return}
  $("tnW").value=""; loadTun();
}
async function tunPorts(){
  const r=await api("/api/tunnel/ports","POST",{}); const m=[];
  (r.a_changes||[]).forEach(c=>m.push(L(`سرور ۱: پورت ${c.from} (مشغول توسط ${c.by||"برنامه‌ی دیگر"}) ← ${c.to}`,`Server 1: port ${c.from} (in use by ${c.by||"another program"}) → ${c.to}`)));
  (r.map||[]).filter(x=>x.a!==x.b).forEach(x=>m.push(L(`سرور ۲: پورت ${x.a} مشغول بود ← منتشر شد روی ${x.b}`,`Server 2: port ${x.a} was busy → published on ${x.b}`)));
  if(!m.length) m.push(L("تداخلی پیدا نشد.","No conflicts found."));
  m.push(L(`فایروال سرور ۱: ${r.fw_a||"-"} | سرور ۲: ${r.fw_b||"-"}`,`Firewall server 1: ${r.fw_a||"-"} | server 2: ${r.fw_b||"-"}`));
  if(r.err) m.push(L("خطا: ","Error: ")+r.err);
  alert(m.join("\n")); load(1); loadTun();
}
// ---- version / feature warnings
function ovExtra(d){
  if($("ver")&&d.ver) $("ver").innerText="v"+d.ver;
  const w=[]; if(!d.fer) w.push(L("python3-cryptography نصب نیست: رمزها رمزنگاری نمی‌شوند و بکاپ کار نمی‌کند.","python3-cryptography is not installed: passwords are not encrypted and backups do not work.")); if(!d.qr) w.push(L("python3-qrcode نصب نیست: QR نمایش داده نمی‌شود.","python3-qrcode is not installed: QR codes are not shown."));
  $("bkWarn").innerText=w.join(" ");
}
// ---- HTTPS
async function savePlainSub(){const r=await api("/api/plainsub","POST",{on:$("plainSub").checked}); if(!r.ok) alert("Error")}
async function loadGame(){
  const d=await api("/api/game"); $("gameOn").checked=!!d.on;
  $("gameKeys").innerHTML=(d.keys||[]).map(k=>`<div>${k.cur===k.want?"✅":"▫️"} ${esc(k.k)} = <b>${esc(k.cur||"n/a")}</b> <span style="color:var(--mu)">(${esc(L("هدف","target"))} ${esc(k.want)})</span></div>`).join("")
    +`<div>${d.qdisc==="fq"?"✅":"▫️"} ${esc(L("صف اصلی کارت شبکه","root qdisc"))} ${esc(d.dev||"?")} = <b>${esc(d.qdisc||"n/a")}</b></div>`;
  $("gameNotes").innerText=(d.notes||[]).join("\n"); $("gameSshd").checked=!!(d.sshd&&d.sshd.on); $("gameCip").checked=!!(d.sshd&&d.sshd.ciphers);
}
async function gameToggle(){
  const on=$("gameOn").checked, r=await api("/api/game","POST",{on});
  if(!r.ok) alert(r.msg||"Error"); else if((r.notes||[]).length) alert(r.notes.join("\n"));
  loadGame(); load(1)
}
async function gameSshdApply(){
  if(!confirm(L("sshd یک‌بار reload می‌شود (همه‌ی پورت‌های SSH، از جمله پورت اصلی شما، لحظه‌ای دوباره گوش می‌دهند؛ نشست‌های باز می‌مانند). ادامه؟","sshd will be reloaded once (every SSH port, your main one included, briefly re-listens; open sessions stay). Continue?"))) return;
  const r=await api("/api/game/sshd","POST",{on:$("gameSshd").checked,ciphers:$("gameCip").checked});
  alert(r.ok?(r.reloaded?L("اعمال شد و sshd reload شد.","Applied; sshd was reloaded."):L("تغییری لازم نبود.","Nothing to change.")):(r.msg||"Error")); loadGame()
}
// ---- Snell
let snellPoll=null;
async function loadSnell(live){
  const d=await api("/api/snell"); if(!d||d.err) return; const j=d.job||{};
  $("snellStatus").innerHTML=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?"snell-server":L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (TCP ","running (TCP ")+d.port+")":L("خاموش","off"))]
    .concat(d.on&&d.fw==="ufw"?[L("ufw: پورت TCP/UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the TCP/UDP port was opened. Open it in your provider's firewall too.")]:[]).map(x=>`<div>${esc(x)}</div>`).join("");
  $("snellJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("snellInst").disabled=!!j.run; $("snellInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب Snell","Install Snell"));
  $("snellTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live){ if(document.activeElement!==$("snellPort")) $("snellPort").value=d.port;
  if($("snellVer").value!=="all") $("snellVer").value=d.ver; $("snellObfs").value=d.obfs; snellRelSw(); }
  $("snellBins").innerHTML=Object.keys(d.bins||{}).map(v=>`<span style="margin-inline-end:.5rem">${d.bins[v]?"✅":"▫️"} v${esc(v)}</span>`).join("")+`<span style="color:var(--mu)">${esc(L("(نسخه‌های ۱ تا ۳ با یک سرور open-snell اجرا می‌شوند)","(versions 1-3 run on one open-snell server)"))}</span>`;
  $("snellAccts").innerHTML=(d.accts||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>IP</td><td></td></tr>`
    +d.accts.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">${a.port} · fp ${esc(a.fp)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.ips.length}/${a.lim}${a.ips.length?"<br><span style='color:var(--mu);font-size:.7rem'>"+a.ips.map(esc).join(", ")+"</span>":""}</td><td style="white-space:nowrap">${acts("snell",a.u)}</td></tr>`).join("")+"</table>"
    +(d.kill_ok===false?`<div style="color:var(--wn);font-size:.74rem;margin-top:.3rem">${esc(L("این کرنل قطع اتصال انتخابی (ss -K) را پشتیبانی نمی‌کند؛ محدودیت IP اعمال نمی‌شود.","This kernel does not support targeted socket kill (ss -K): the IP limit is not enforced."))}</div>`:""):"";
  window._snellAccts=d.accts||[];
  $("snellKeys").innerHTML=(d.keys||[]).length?`<table style="width:100%;border-collapse:collapse">`+(d.keys).map(k=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(k.id)}</b></td><td>${k.port} <span style="color:var(--mu)">fp ${esc(k.fp)}</span></td><td>v${esc(k.ver)}${k.obfs!=="off"?" · "+esc(k.obfs):""}${k.mode&&k.mode!=="default"?" · "+esc(k.mode):""}${k.exact?"":` <span title="${esc(L("باینری این نسخه نصب نیست؛ سرور پیش‌فرض (v5) اجرا می‌شود. نسخهٔ همین کلید را از بالا نصب کن.","The binary of this version is not installed; the default server (v5) runs it. Install this version above."))}">⚠️</span>`}</td><td>${k.acct?"👤 "+esc(k.acct):esc(L("آزاد","free"))}</td><td>${k.acct?"":`<button class="btn btn-s btn-d" data-id="${esc(k.id)}" onclick="snellKeyDel(this.dataset.id)">✕</button>`}</td></tr>`).join("")+"</table>":"";
  const e=$("snellLine"); e.style.display=d.on&&d.line?"block":"none"; e.innerText=d.line||""; $("snellRegen").style.display=d.on?"inline":"none";
  if(j.run&&!snellPoll) snellPoll=setInterval(loadSnell,3000);
  if(!j.run&&snellPoll){clearInterval(snellPoll); snellPoll=null}
}
function snellRelSw(){const v=$("snellVer").value, known=v==="all"||v==="1"||v==="2"||v==="3"||v==="4"||v==="5"||v==="6"; $("snellRel").classList.toggle("hid",known);
  if(known) $("snellRel").value=""}
async function snellInstall(){
  if(!confirm(L("snell-server از سرور رسمی Surge دانلود می‌شود. SSH و Dropbear تغییری نمی‌کنند. ادامه؟","snell-server will be downloaded from Surge's own server. SSH and Dropbear are not changed. Continue?"))) return;
  const r=await api("/api/snell/install","POST",{ver:$("snellVer").value,rel:$("snellRel").value}); if(!r.ok) alert(r.msg||"Error"); loadSnell()
}
async function snellToggle(){
  const d=await api("/api/snell"), r=await api("/api/snell","POST",{on:!d.on,port:$("snellPort").value,obfs:$("snellObfs").value});
  if(!r.ok) alert(r.msg||"Error"); loadSnell()
}
async function snellEdit(u){
  const a=(window._snellAccts||[]).find(x=>x.u===u); if(!a) return;
  const d=await api("/api/snell"), free=(d.keys||[]).filter(k=>!k.acct||k.acct===u);
  $("snEu").value=u; $("snETit").innerText=L("ویرایش اکانت Snell: ","Edit Snell account: ")+u;
  $("snEkey").innerHTML=free.map(k=>`<option value="${esc(k.id)}">${esc(k.id)} · ${k.port} · v${esc(k.ver)}${k.obfs!=="off"?" · "+esc(k.obfs):""}${k.acct?" ("+esc(L("فعلی","current"))+")":""}</option>`).join("");
  if(a.key) $("snEkey").value=a.key; else $("snEkey").insertAdjacentHTML("afterbegin",`<option value="">${esc(L("کلید فعلی (قدیمی) ","current (legacy) "))}${a.port}</option>`), $("snEkey").value="";
  $("snEex").value=a.tm==="tunnel"?"B":"A"; $("snEen").value=a.en==="B"?"B":"A"; $("snEq").value=a.q; $("snEl").value=a.lim; $("snEd").value=""; $("snEnever").checked=false; $("snErst").checked=false;
  $("snEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("snEdit").classList.remove("hid")
}
async function snellSave(){
  const b={edit:1,u:$("snEu").value,q:$("snEq").value,l:$("snEl").value,d:$("snEd").value||"0",rst:$("snErst").checked,never:$("snEnever").checked,key:$("snEkey").value,tm:$("snEex").value==="B"?"tunnel":"direct",en:$("snEen").value};
  const r=await api("/api/snell/acct","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("snEdit").classList.add("hid"); loadSnell()
}
async function snellCap(u){
  const e=$("snellCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت Connect بزن.","Listening for 10 s… press Connect in the client now.");
  const r=await api("/api/snell/capture","POST",{u,secs:10}); if(!r.ok){e.innerText=r.msg||"Error";return}
  const V={none:L("هیچ بسته‌ای به این پورت نرسید: کلاینت وصل نشد یا چیزی در مسیر بسته است (فایروال هاست، IP/پورت اشتباه).","No packet reached this port: the client did not connect, or something on the way blocks it (provider firewall, wrong IP/port)."),
    no_data:L("اتصال TCP برقرار شد ولی کلاینت چیزی نفرستاد.","TCP connected but the client sent nothing."),
    silent:L("کلاینت داده فرستاد ولی سرور هیچ جوابی نداد. معمولاً یعنی PSK، obfs یا نسخهٔ پروتکل کلاینت با سرور نمی‌خواند (Snell بی‌صدا رد می‌کند). این تفسیر است نه اثبات.","The client sent data but the server answered nothing. Usually the PSK, obfs or protocol version of the client does not match the server (Snell drops silently). An interpretation, not proof."),
    psk:L("سرور لاگ کرد «Decryption failed / message authentication failed»: اتصال رسید و obfs خوانده شد ولی رمزگشایی نشد. یا PSK کلاینت با سرور فرق دارد، یا لایهٔ رمزنگاری کلاینت برای این نسخه با سرور نمی‌خواند (اگر نسخهٔ دیگری از همین پنل با همین کلاینت کار می‌کند، مشکل از پیاده‌سازی کلاینت است).","The server logged “Decryption failed / message authentication failed”: the connection arrived and was read but could not be decrypted. Either the client's PSK differs from the server's, or the client's cipher layer for this version does not match the server (if another version from this panel works with the same client, the client implementation is the suspect)."),
    answered:L("سرور جواب داد: handshake رد نشده؛ مشکل جای دیگری است (مسیر برگشت، کلاینت).","The server answered: the handshake was not rejected; the problem is elsewhere (return path, client).")}[r.verdict];
  const G=r.gen_mismatch?L("⚠️ اندازهٔ بسته‌های کلاینت نشان می‌دهد نسخهٔ "+r.client_gen+" صحبت می‌کند ولی کلید این اکانت "+r.key_gen+" است (نسخهٔ کلاینت و کلید را یکی کن). این حدس از اندازهٔ بسته‌هاست.","⚠️ The client's packet sizes look like "+r.client_gen+" but this account's key is "+r.key_gen+" (make client and key the same version). A guess from packet sizes.")+"\n":"";
  e.innerText=V+"\n"+G+(r.fp?"PSK fingerprint (panel): "+r.fp+" — "+L("باید با اثرانگشت PSK در لاگ کلاینت یکی باشد؛ اگر فرق دارد، پروفایل کلاینت کهنه است (کلید عوض شده).","must equal the PSK fingerprint in the client log; if it differs the client profile is stale (the key was changed).")+"\n":"")+(r.log&&r.log.length?"server log: "+r.log.join(" | ")+"\n":"")+(r.rows||[]).map(x=>`${x.ip}:${x.port}  → ${x.c2s} B (${x.pk_c2s} pk)  ← ${x.s2c} B (${x.pk_s2c} pk)${x.syn?" SYN":""}${x.fin_srv?" server-FIN":""}${x.rst_srv?" server-RST":""}`).join("\n")
}
async function snellDl(u){
  const fmt=$("snFmt").value, ver=$("snFver").value;
  const r=await fetch("/api/snell/acct/file?u="+encodeURIComponent(u)+"&fmt="+fmt+"&ver="+ver,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-"+u+".txt");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
async function snellDel(u){ if(!confirm(L("حذف اکانت Snell ","Delete Snell account ")+u+"؟")) return; await api("/api/snell/acct/del","POST",{u}); loadSnell() }
const NSSH_IDS=["npw","ncx","npt"];                             // the In / Out choices (nen, nex) stay for every protocol
function ntSel(){return [...document.querySelectorAll("#ntp input:checked")].map(i=>i.dataset.p)}
function ntypeSw(){
  const ps=ntSel(), has=p=>ps.includes(p), sn=has("snell"), ssh=has("ssh"), onlyAw=ps.length===1&&(has("awg")||has("wgu")||has("hy2")), onlyMt=ps.length===1&&has("mtp");
  $("nkeyBox").classList.toggle("hid",!sn);
  NSSH_IDS.forEach(i=>{const b=$(i).closest("div"); if(b) b.classList.toggle("hid",!ssh)});
  ["nen","nex"].forEach(i=>{const b=$(i).closest("div"); if(b) b.classList.toggle("hid",onlyMt)});                // MTProto has no In / Out choice
  $("nHint").style.display=$("nCx").style.display=ssh?"":"none";
  { const nb=$("nl").closest("div"); if(nb) nb.classList.toggle("hid",onlyAw) }              // AmneziaWG: 1 key = 1 device, there is no IP limit
  if(sn) loadSnellKeys()
}
async function loadSnellKeys(){
  const d=await api("/api/snell"); if(!d||d.err) return; const free=(d.keys||[]).filter(k=>!k.acct);
  const cur=$("nkey").value;
  $("nkey").innerHTML=`<option value="">${esc(L("🆕 خودکار: کلید جدید ساخته و وصل می‌شود","🆕 Automatic: a new key is made and linked"))}</option>`+free.map(k=>`<option value="${esc(k.id)}">${esc(k.id)} · ${k.port} · v${esc(k.ver)}${k.obfs!=="off"?" · "+esc(k.obfs):""}</option>`).join("");
  if(cur&&free.some(k=>k.id===cur)) $("nkey").value=cur
}
function skVerSw(){const v=$("skVer").value, v6=v==="6"; if(v6) $("skObfs").value="off"; $("skObfs").disabled=v6; $("skMode").classList.toggle("hid",!v6); if(!v6) $("skMode").value="default";
  $("skWarn").innerText=(+v>=4&&!v6&&$("skObfs").value==="tls")?L("⛔ obfs tls با Snell v4/v5 کار نمی‌کند (آزمون واقعی با کلاینت مرجع: tls ناموفق، http و بدون obfs موفق). obfs را خاموش یا http بگذار، یا برای tls از v3 استفاده کن.","⛔ obfs tls does not work with Snell v4/v5 (field test with the reference client: tls failed, http and off worked). Use obfs off or http, or v3 for tls."):""}
async function snellKeyAdd(){
  const n=Math.min(Math.max(parseInt($("skCount").value)||1,1),20); let err="";
  for(let i=0;i<n;i++){
    const r=await api("/api/snell/key","POST",{port:i===0?$("skPort").value:"",obfs:$("skObfs").value,ver:$("skVer").value,mode:$("skMode").value});
    if(!r.ok){err=r.msg||"Error";break}
  }
  $("skPort").value=""; if(err) alert(err); loadSnell()
}
async function snellKeyDel(id){ if(!confirm(L("حذف کلید ","Delete key ")+id+"؟")) return; const r=await api("/api/snell/key/del","POST",{id}); if(!r.ok) alert(r.msg||"Error"); loadSnell() }
async function snellRegen(){
  if(!confirm(L("کلید جدید ساخته می‌شود و همه‌ی کلاینت‌ها باید آن را عوض کنند. ادامه؟","A new key is generated; every client must change it. Continue?"))) return;
  const r=await api("/api/snell/regen","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadSnell()
}
// ---- AmneziaWG
let awgPoll=null;
async function loadAwg(live){
  const d=await api("/api/awg"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.module?"kernel module":(d.userspace?"amneziawg-go":L("بدون ماژول","no module")))+(d.ver?" · "+d.ver:""):L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (UDP ","running (UDP ")+d.port+")":L("خاموش","off")),
    (d.ok31?"✅ ":"⚠️ ")+L("هستهٔ لینوکس: ","Linux kernel: ")+d.kernel+(d.ok31?"":L(" — پروفایل ۳.۱ به هستهٔ ۶.۷ یا بالاتر نیاز دارد","  — the 3.1 profile needs kernel 6.7+"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the UDP port was opened. Open it in your provider's firewall too."));
  $("awgStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("awgJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("awgKern").disabled=!!j.run; $("awgKern").classList.toggle("hid",!!d.ok31);
  $("awgInst").disabled=!!j.run; $("awgInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب AmneziaWG","Install AmneziaWG"));
  $("awgTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live){ if(document.activeElement!==$("awgPort")) $("awgPort").value=d.port||"";
  if(!d.on) $("awgProf").value=d.profile; $("awgProf").disabled=!!d.on; }
  const p=d.params; $("awgParams").innerHTML=p?"Profile "+esc(d.profile)+" · Jc="+p.jc+" Jmin="+p.jmin+" Jmax="+p.jmax+" S1-4="+[p.s1,p.s2,p.s3,p.s4].join("/")+" H1-4="+[p.h1,p.h2,p.h3,p.h4].map(esc).join("/")+(p.hpk_fp?" · key fp "+esc(p.hpk_fp):"")+(p.cpa?" · pad "+esc(p.cpa):"")+` · MTU ${d.mtu} <a href="#" onclick="awgRegen();return false">${esc(L("پارامترهای جدید","new parameters"))}</a>`:"";
  window._awgPeers=d.peers||[];
  $("awgPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>${esc(L("اتصال","Link"))}</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">${esc(a.ip)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.hs==null?esc(L("بدون هندشیک","no handshake")):esc(a.hs+" s")}${a.ep?"<br><span style='color:var(--mu)'>"+esc(a.ep)+"</span>":""}</td><td style="white-space:nowrap">${acts("awg",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!awgPoll) awgPoll=setInterval(loadAwg,3000);
  if(!j.run&&awgPoll){clearInterval(awgPoll); awgPoll=null}
}
async function awgInstall(){
  if(!confirm(L("AmneziaWG از PPA رسمی Amnezia نصب می‌شود (ماژول کرنل با DKMS ساخته می‌شود؛ چند دقیقه طول می‌کشد). SSH، Dropbear و Snell تغییری نمی‌کنند. ادامه؟","AmneziaWG will be installed from the official Amnezia PPA (the kernel module is built with DKMS; takes a few minutes). SSH, Dropbear and Snell are not changed. Continue?"))) return;
  await api("/api/awg/install","POST",{}); loadAwg()
}
async function awgKernel(){
  if(!confirm(L("کرنل جدید (HWE ۶.۸) نصب می‌شود؛ چند دقیقه طول می‌کشد. سرور ری‌استارت نمی‌شود: بعد از پایان، خودت و آگاهانه ری‌استارت کن (SSH، Dropbear، Snell و پنل ۱ تا ۳ دقیقه قطع می‌شوند) و بعد AmneziaWG را نصب کن. فقط اوبونتو. ادامه؟","A new kernel (HWE 6.8) will be installed; it takes a few minutes. The server is NOT restarted: restart it yourself afterwards (SSH, Dropbear, Snell and the panel are down for 1-3 minutes), then install AmneziaWG. Ubuntu only. Continue?"))) return;
  const r=await api("/api/awg/kernel","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadAwg()
}
async function awgToggle(){
  const d=await api("/api/awg"), r=await api("/api/awg","POST",{on:!d.on,port:$("awgPort").value,profile:$("awgProf").value});
  if(!r.ok) alert(r.msg||"Error"); else if(r.regenerated&&(d.peers||[]).length) alert(L("پارامترها عوض شد: کانفیگ همهٔ اکانت‌ها را دوباره دانلود و وارد کن.","Parameters changed: download and import every account's config again."));
  loadAwg()
}
async function awgRegen(){
  if(!confirm(L("پارامترها و کلید سرور جدید ساخته می‌شود و کانفیگ همهٔ اکانت‌ها باید دوباره وارد شود. ادامه؟","New parameters will be generated; every account must import its config again. Continue?"))) return;
  const r=await api("/api/awg/regen","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadAwg()
}
async function awgDl(u){
  const fmt=$("awgFmt").value, r=await fetch("/api/awg/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-"+u+".conf");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
async function awgCap(u){
  const e=$("awgCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت وصل شو.","Listening for 10 s… connect in the client now.");
  const r=await api("/api/awg/capture","POST",{u,secs:10}); if(!r.ok){e.innerText=r.msg||"Error";return}
  const V={ok:L("هندشیک موفق است: کلاینت وصل است.","Handshake is fresh: the client is connected."),
    none:L("هیچ بستهٔ UDP به این پورت نرسید: آدرس، پورت یا فایروال (هاست و سرور) را بررسی کن.","No UDP packet reached the port: check the address, the port and the firewalls (provider and server)."),
    params:L("بسته می‌رسد ولی endpoint هم‌تای کلاینت هیچ‌وقت عوض نشد: S1–S4، H1–H4 یا کلید HeaderProtectionKey کلاینت با سرور فرق دارد. کانفیگ را دوباره از همین‌جا دانلود و وارد کن.","Packets arrive but the peer's endpoint never changed: S1-S4, H1-H4 or the HeaderProtectionKey differ between client and server. Download the config again and re-import it."),
    handshake:L("endpoint عوض شد ولی هندشیک کامل نشد: معمولاً I1/مبهم‌سازی نمی‌خواند یا کلید این اکانت نیست. کانفیگ تازه وارد کن.","The endpoint changed but no handshake completed: usually I1/obfuscation does not match, or the key is not this account's. Import a fresh config."),
    over:L("این اکانت حجم یا تاریخش تمام شده؛ از اینترفیس برداشته شده است.","This account is over its volume or date; its peer is removed from the interface.")}[r.verdict];
  e.innerText=V+"\n"+L("(تفسیر، نه اثبات؛ قاعده‌ها از مستند نصب‌کنندهٔ AmneziaWG)","(an interpretation, not proof; rules from the AmneziaWG installer documentation)")+"\n"+(r.rows||[]).map(x=>`${x.ip}  → ${x.in} pk / ${x.bin} B   ← ${x.out} pk / ${x.bout} B`).join("\n")+`\nrx ${r.rx} B · tx ${r.tx} B · endpoint ${r.ep||"-"} · handshake ${r.hs==null?"-":r.hs+" s ago"}`
}
function awgEdit(u){
  const a=(window._awgPeers||[]).find(x=>x.u===u); if(!a) return;
  $("awEu").value=u; $("awETit").innerText=L("ویرایش اکانت AmneziaWG: ","Edit AmneziaWG account: ")+u;
  $("awEex").value=a.tm==="tunnel"?"B":"A"; $("awEen").value=a.en==="B"?"B":"A"; $("awEq").value=a.q; $("awEd").value=""; $("awEnever").checked=false; $("awErst").checked=false; $("awEkey").checked=false;
  $("awEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("awEdit").classList.remove("hid")
}
async function awgSave(){
  const b={edit:1,u:$("awEu").value,q:$("awEq").value,d:$("awEd").value||"0",rst:$("awErst").checked,never:$("awEnever").checked,newkey:$("awEkey").checked,tm:$("awEex").value==="B"?"tunnel":"direct",en:$("awEen").value};
  const r=await api("/api/awg/peer","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("awEdit").classList.add("hid"); loadAwg()
}
async function awgDel(u){ if(!confirm(L("حذف اکانت AmneziaWG ","Delete AmneziaWG account ")+u+"؟")) return; await api("/api/awg/peer/del","POST",{u}); $("awgCapOut").style.display="none"; loadAwg() }
let wguPoll=null;
async function loadWgu(live){
  const d=await api("/api/wgu"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.support==="kernel"?"kernel module":(d.support==="go"?"wireguard-go":L("بدون پشتیبانی","no support"))):L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (UDP ","running (UDP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the UDP port was opened. Open it in your provider's firewall too."));
  $("wguStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("wguJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("wguInst").disabled=!!j.run; $("wguInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب WireGuard","Install WireGuard"));
  $("wguTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live&&document.activeElement!==$("wguPort")) $("wguPort").value=d.port||"";
  window._wguPeers=d.peers||[];
  $("wguPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>${esc(L("اتصال","Link"))}</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">${esc(a.ip)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.hs==null?esc(L("بدون هندشیک","no handshake")):esc(a.hs+" s")}${a.ep?"<br><span style='color:var(--mu)'>"+esc(a.ep)+"</span>":""}</td><td style="white-space:nowrap">${acts("wgu",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!wguPoll) wguPoll=setInterval(loadWgu,3000);
  if(!j.run&&wguPoll){clearInterval(wguPoll); wguPoll=null}
}
async function udpCapShow(out,r,msgs){
  const e=$(out); if(!r.ok){e.innerText=r.msg||"Error";return}
  e.innerText=msgs[r.verdict]+"\n"+L("(تفسیر، نه اثبات)","(an interpretation, not proof)")+"\n"+(r.rows||[]).map(x=>`${x.ip}  → ${x.in} pk / ${x.bin} B   ← ${x.out} pk / ${x.bout} B`).join("\n")
    +(r.rx!==undefined?`\nrx ${r.rx} B · tx ${r.tx} B · endpoint ${r.ep||"-"} · handshake ${r.hs==null?"-":r.hs+" s ago"}`:"")+(r.log?"\n--- log ---\n"+r.log:"")
}
async function wguCap(u){
  const e=$("wguCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در برنامهٔ WireGuard وصل شو.","Listening for 10 s… connect in the WireGuard app now.");
  const r=await api("/api/wgu/capture","POST",{u,secs:10});
  udpCapShow("wguCapOut",r,{ok:L("هندشیک موفق است: کلاینت وصل است. اگر اینترنت نمی‌آید مشکل از مسیر برگشت/NAT سرور است.","Handshake is fresh: the client is connected. If there is no internet, the problem is the return path / NAT on the server."),
    none:L("هیچ بستهٔ UDP به این پورت نرسید: پورت در فایروال هاست/سرور بسته است یا ISP یا فیلترینگ بسته را نمی‌رساند (WireGuard ساده را فیلترینگ ایران معمولاً می‌بندد؛ AmneziaWG را امتحان کن).","No UDP packet reached the port: the port is closed in the provider/server firewall, or the ISP / censorship drops it (plain WireGuard is commonly blocked in Iran; try AmneziaWG)."),
    handshake:L("بسته می‌رسد ولی هندشیک کامل نشد: کلید این اکانت با کانفیگ کلاینت یکی نیست (کانفیگ را دوباره دانلود کن) یا پاسخ سرور به کلاینت نمی‌رسد (بستهٔ برگشتی فیلتر می‌شود).","Packets arrive but no handshake completed: the client's key is not this account's (download the config again) or the server's reply never reaches the client (filtered)."),
    over:L("این اکانت حجم یا تاریخش تمام شده.","This account is over its volume or date.")})
}
async function hyCap(){
  const e=$("hyCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت Hysteria وصل شو.","Listening for 10 s… connect in the Hysteria client now.");
  const r=await api("/api/hy2/capture","POST",{secs:10});
  udpCapShow("hyCapOut",r,{down:L("سرویس Hysteria روشن نیست؛ لاگ پایین را ببین.","The Hysteria service is not running; see the log below."),
    none:L("هیچ بستهٔ UDP به این پورت نرسید: پورت در فایروال هاست/سرور بسته است یا ISP/فیلترینگ UDP یا QUIC را می‌بندد. پورت دیگری (بالای ۱۰۰۰۰) امتحان کن.","No UDP packet reached the port: the port is closed in the provider/server firewall, or the ISP / censorship drops UDP or QUIC. Try another port (above 10000)."),
    seen:L("بسته‌ها به سرور می‌رسند: مشکل از احراز هویت/گواهی است. نام کاربری و رمز لینک، pinSHA256 و SNI را در کلاینت چک کن و لاگ پایین را ببین.","Packets reach the server: the problem is authentication / the certificate. Check the user name and password, pinSHA256 and SNI in the client, and see the log below.")})
}
async function wguInstall(){
  if(!confirm(L("بستهٔ wireguard-tools از مخزن رسمی سیستم نصب می‌شود. SSH، Dropbear و Snell تغییری نمی‌کنند. ادامه؟","The wireguard-tools package will be installed from the system repository. SSH, Dropbear and Snell are not changed. Continue?"))) return;
  await api("/api/wgu/install","POST",{}); loadWgu()
}
async function wguToggle(){
  const d=await api("/api/wgu"), np=$("wguPort").value, chg=d.on&&np&&+np!==d.port, r=await api("/api/wgu","POST",{on:chg?true:!d.on,port:np});
  if(!r.ok) alert(r.msg||"Error"); loadWgu()
}
async function wguDl(u){
  const fmt=$("wguFmt").value, r=await fetch("/api/wgu/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-wg-"+u+".conf");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
function wguEdit(u){
  const a=(window._wguPeers||[]).find(x=>x.u===u); if(!a) return;
  $("wgEu").value=u; $("wgETit").innerText=L("ویرایش اکانت WireGuard: ","Edit WireGuard account: ")+u;
  $("wgEex").value=a.tm==="tunnel"?"B":"A"; $("wgEen").value=a.en==="B"?"B":"A"; $("wgEq").value=a.q; $("wgEd").value=""; $("wgEnever").checked=false; $("wgErst").checked=false; $("wgEkey").checked=false;
  $("wgEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("wgEdit").classList.remove("hid")
}
async function wguSave(){
  const b={edit:1,u:$("wgEu").value,q:$("wgEq").value,d:$("wgEd").value||"0",rst:$("wgErst").checked,never:$("wgEnever").checked,newkey:$("wgEkey").checked,tm:$("wgEex").value==="B"?"tunnel":"direct",en:$("wgEen").value};
  const r=await api("/api/wgu/peer","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("wgEdit").classList.add("hid"); loadWgu()
}
async function wguDel(u){ if(!confirm(L("حذف اکانت WireGuard ","Delete WireGuard account ")+u+"؟")) return; await api("/api/wgu/peer/del","POST",{u}); loadWgu() }
let hyPoll=null;
async function loadHy(live){
  const d=await api("/api/hy2"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.ver||"ok"):L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (UDP ","running (UDP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the UDP port was opened. Open it in your provider's firewall too."));
  $("hyStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("hyJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("hyInst").disabled=!!j.run; $("hyInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب Hysteria 2","Install Hysteria 2"));
  $("hyTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live&&document.activeElement!==$("hyPort")) $("hyPort").value=d.port||"";
  window._hyPeers=d.peers||[];
  $("hyPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج با IP سرور ۲","Leaves with server 2's IP"))}">Out S2</span>`:""}</td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td style="white-space:nowrap">${acts("hy2",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!hyPoll) hyPoll=setInterval(loadHy,3000);
  if(!j.run&&hyPoll){clearInterval(hyPoll); hyPoll=null}
}
async function hyInstall(){
  if(!confirm(L("فایل Hysteria 2 از GitHub (انتشار رسمی apernet/hysteria) دانلود و با SHA-256 بررسی می‌شود. SSH، Dropbear و Snell تغییری نمی‌کنند. ادامه؟","The Hysteria 2 binary will be downloaded from GitHub (official apernet/hysteria release) and checked with SHA-256. SSH, Dropbear and Snell are not changed. Continue?"))) return;
  await api("/api/hy2/install","POST",{}); loadHy()
}
async function hyToggle(){
  const d=await api("/api/hy2"), np=$("hyPort").value, chg=d.on&&np&&+np!==d.port, r=await api("/api/hy2","POST",{on:chg?true:!d.on,port:np});             // a new port while it runs = apply it, not turn off
  if(!r.ok) alert(r.msg||"Error"); loadHy()
}
async function hyDl(u){
  const fmt=$("hyFmt").value, r=await fetch("/api/hy2/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-hy2-"+u+".txt");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
function hyEdit(u){
  const a=(window._hyPeers||[]).find(x=>x.u===u); if(!a) return;
  $("hyEu").value=u; $("hyETit").innerText=L("ویرایش اکانت Hysteria 2: ","Edit Hysteria 2 account: ")+u;
  $("hyEex").value=a.tm==="tunnel"?"B":"A"; $("hyEen").value=a.en==="B"?"B":"A"; $("hyEq").value=a.q; $("hyEd").value=""; $("hyEnever").checked=false; $("hyErst").checked=false; $("hyEkey").checked=false;
  $("hyEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("hyEdit").classList.remove("hid")
}
async function hySave(){
  const b={edit:1,u:$("hyEu").value,q:$("hyEq").value,d:$("hyEd").value||"0",rst:$("hyErst").checked,never:$("hyEnever").checked,newkey:$("hyEkey").checked,tm:$("hyEex").value==="B"?"tunnel":"direct",en:$("hyEen").value};
  const r=await api("/api/hy2/peer","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("hyEdit").classList.add("hid"); loadHy()
}
async function hyDel(u){ if(!confirm(L("حذف اکانت Hysteria 2 ","Delete Hysteria 2 account ")+u+"؟")) return; await api("/api/hy2/peer/del","POST",{u}); loadHy() }
// ---- VLESS Reality
let rlPoll=null;
async function loadRl(live){
  const d=await api("/api/reality"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.ver||"xray"):L("نشده","no")),(d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (TCP ","running (TCP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت TCP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the TCP port was opened. Open it in your provider's firewall too."));
  $("rlStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("rlJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("rlInst").disabled=!!j.run; $("rlInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره (آخرین نسخه)","Reinstall (latest)"):L("نصب Xray","Install Xray"));
  $("rlTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی خودکار","Enable (automatic)");
  if(!live){ if(document.activeElement!==$("rlPort")) $("rlPort").value=d.on?d.port:""; if(document.activeElement!==$("rlSni")) $("rlSni").value=d.on?d.sni:"";
  $("rlFp").value=d.fp||"chrome"; }
  $("rlParams").innerHTML=d.sni?`SNI ${esc(d.sni)} · fp ${esc(d.fp)} · flow xtls-rprx-vision · key fp ${esc(d.pbk_fp)} · shortId ${esc(d.sid)} <a href="#" onclick="rlScan();return false">${esc(L("تست دوبارهٔ سایت‌ها","re-test sites"))}</a> · <a href="#" onclick="rlRegen();return false">${esc(L("کلید جدید","new keys"))}</a>`:"";
  $("rlTests").innerHTML=(d.tests||[]).length?(d.tests).map(t=>`${t.ok&&t.h2?"✅":"❌"} ${esc(t.host)} ${t.ok?t.ms+" ms":"—"}${t.ok&&!t.h2?" (no h2)":""}${t.host===d.sni?" ← "+esc(L("انتخاب‌شده","chosen")):""}`).join(" · "):"";
  window._rlPeers=d.peers||[];
  $("rlPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>IP</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">id ${esc(a.fp)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.ips.length}/${a.lim>0?a.lim:"∞"}${a.ips.length?"<br><span style='color:var(--mu);font-size:.7rem'>"+a.ips.map(esc).join(", ")+"</span>":""}${a.blocked.length?"<br><span style='color:var(--wn)'>⛔ "+a.blocked.map(esc).join(", ")+"</span>":""}</td><td style="white-space:nowrap">${acts("rl",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!rlPoll) rlPoll=setInterval(loadRl,3000);
  if(!j.run&&rlPoll){clearInterval(rlPoll); rlPoll=null}
}
async function rlInstall(){
  if(!confirm(L("آخرین نسخهٔ Xray-core از GitHub رسمی XTLS دانلود می‌شود (چک‌سام SHA-256 با فایل .dgst منتشرشده مقایسه می‌شود). SSH، Dropbear، Snell و AmneziaWG تغییری نمی‌کنند. ادامه؟","The latest Xray-core is downloaded from XTLS's official GitHub (SHA-256 is compared with the published .dgst). SSH, Dropbear, Snell and AmneziaWG are not changed. Continue?"))) return;
  await api("/api/reality/install","POST",{}); loadRl()
}
async function rlToggle(){
  const d=await api("/api/reality");
  if(!d.on&&!confirm(L("پورت، سایت پوششی و کلیدها خودکار انتخاب می‌شوند (تست سایت‌ها از خود سرور حدود ۶ ثانیه طول می‌کشد). ادامه؟","The port, camouflage site and keys are chosen automatically (testing the sites from the server takes about 6 seconds). Continue?"))) return;
  const r=await api("/api/reality","POST",{on:!d.on,port:$("rlPort").value,sni:$("rlSni").value,fp:$("rlFp").value}); if(!r.ok) alert(r.msg||"Error"); loadRl()
}
async function rlScan(){ const r=await api("/api/reality/scan","POST",{}); if(!r.ok) alert(r.msg||"Error"); else alert(r.best?L("بهترین سایت: ","Best site: ")+r.best+L(" (برای عوض کردن، SNI را در کادر بنویس و «فعال‌سازی» را بزن؛ بدون تغییر ماند.)"," (to switch, type it into the SNI box and press Enable; nothing was changed)"):L("هیچ سایتی TLS 1.3 + HTTP/2 نداد.","No site answered with TLS 1.3 + HTTP/2.")); loadRl() }
async function rlRegen(){
  if(!confirm(L("کلید عمومی و shortId جدید ساخته می‌شود و لینک همهٔ اکانت‌ها باید دوباره وارد شود. ادامه؟","A new public key and short id are generated; every account must import its link again. Continue?"))) return;
  const r=await api("/api/reality/regen","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadRl()
}
async function rlDl(u){
  const fmt=$("rlFmt").value, r=await fetch("/api/reality/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-"+u+".txt");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000);
  if(fmt==="link"){try{await navigator.clipboard.writeText(await (await fetch(URL.createObjectURL(bl))).text())}catch(x){}}
}
async function rlCap(u){
  const e=$("rlCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت وصل شو.","Listening for 10 s… connect in the client now.");
  const r=await api("/api/reality/capture","POST",{u,secs:10}); if(!r.ok){e.innerText=r.msg||"Error";return}
  const V={ok:L("ترافیک همین اکانت شمرده شد: UUID، کلید عمومی، shortId و SNI درست است و کلاینت وصل است.","This account's traffic was counted: the UUID, public key, short id and SNI are right and the client is connected."),
    none:L("هیچ اتصالی به این پورت نرسید: آدرس، پورت یا فایروال (هاست و سرور) را بررسی کن.","No connection reached the port: check the address, the port and the firewalls (provider and server)."),
    auth:L("اتصال رسید ولی ترافیکی برای این اکانت شمرده نشد: UUID، کلید عمومی، shortId یا SNI کلاینت با سرور فرق دارد (در این حالت سرور مثل سایت پوششی رفتار می‌کند). لینک تازه از همین‌جا بگیر.","Connections arrived but nothing was counted for this account: the client's UUID, public key, short id or SNI differ from the server (the server then behaves like the camouflage site). Take a fresh link from here."),
    over:L("این اکانت حجم یا تاریخش تمام شده و از سرور برداشته شده است.","This account is over its volume or date and is left out of the server config.")}[r.verdict];
  e.innerText=V+"\n"+L("(تفسیر، نه اثبات؛ Reality شکست احراز هویت را از شبکه پنهان می‌کند و فقط شمارندهٔ اکانت قطعی است)","(an interpretation, not proof; Reality hides a failed login from the network, only the account's own counter is conclusive)")+"\n"+(r.rows||[]).map(x=>`${x.ip}:${x.port}  → ${x.c2s} B  ← ${x.s2c} B`).join("\n")+`\ncounted ${r.counted} B`
}
function rlEdit(u){
  const a=(window._rlPeers||[]).find(x=>x.u===u); if(!a) return;
  $("rlEu").value=u; $("rlETit").innerText=L("ویرایش اکانت Reality: ","Edit Reality account: ")+u; $("rlEex").value=a.tm==="tunnel"?"B":"A"; $("rlEen").value=a.en==="B"?"B":"A"; $("rlEq").value=a.q; $("rlEl").value=a.lim; $("rlEd").value=""; $("rlEnever").checked=false; $("rlErst").checked=false; $("rlEid").checked=false;
  $("rlEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":""); $("rlEdit").classList.remove("hid")
}
async function rlSave(){
  const r=await api("/api/reality/peer","POST",{edit:1,u:$("rlEu").value,q:$("rlEq").value,l:$("rlEl").value,d:$("rlEd").value||"0",rst:$("rlErst").checked,never:$("rlEnever").checked,newid:$("rlEid").checked,tm:$("rlEex").value==="B"?"tunnel":"direct",en:$("rlEen").value});
  if(!r.ok){alert(r.msg||"Error");return} $("rlEdit").classList.add("hid"); loadRl()
}
async function rlDel(u){ if(!confirm(L("حذف اکانت Reality ","Delete Reality account ")+u+"؟")) return; await api("/api/reality/peer/del","POST",{u}); $("rlCapOut").style.display="none"; loadRl() }
async function loadAllow(){const d=await api("/api/allow"); $("alwList").value=(d.list||[]).join("\n"); $("alwMe").innerText=L("آدرس فعلی تو: ","Your current address: ")+(d.me||"")}
async function saveAllow(){
  const r=await api("/api/allow","POST",{list:$("alwList").value});
  alert(r.ok?(r.list.length?L("ذخیره شد. فقط این آدرس‌ها به پنل می‌رسند.","Saved. Only these addresses can reach the panel."):L("ذخیره شد: همه‌ی آدرس‌ها مجازند.","Saved: every address is allowed.")):(r.msg||"Error")); loadAllow()
}
async function loadCert(){loadAllow(); loadGame(); const d=await api("/api/cert"); $("plainSub").checked=!!d.plain_sub; $("certInfo").innerText=(d.https?"HTTPS: ON":L("HTTPS: OFF (HTTP ساده)","HTTPS: OFF (plain HTTP)"))+"\n"+(d.info||"")}
async function saveCert(){
  const dom=$("tlsUpDom").value.trim();
  const r=await api("/api/cert","POST",{cert:$("certPem").value,key:$("certKey").value});
  if(!r.ok){alert(r.msg||"Error");return}
  if(dom){const r2=await api("/api/tls/save","POST",{domain:dom}); if(!r2.ok) alert(r2.msg||"Error")}
  alert("گواهی جدید فعال شد (اتصال‌های بعدی از آن استفاده می‌کنند)"); $("certPem").value="";$("certKey").value="";$("tlsUpDom").value=""; loadCert(); loadTls(true);
}
// ---- SSH over TLS tab
const lst=s=>String(s||"").split(/[\s,;]+/).filter(Boolean);
function tlsSrcUi(){
  const own=$("tlsSrc").value==="own", pv=$("tlsProv").value;
  $("tlsFree").classList.toggle("hid",own); $("tlsOwnB").classList.toggle("hid",!own);
  $("tlsDuckN").classList.toggle("hid",pv!=="duckdns"); $("tlsDuckT").classList.toggle("hid",pv!=="duckdns"); $("tlsSufB").classList.toggle("hid",pv!=="custom");
  const N={sslip:L("نام دامنه از IP سرور ساخته می‌شود (مثل <bdi dir='ltr'>1-2-3-4.sslip.io</bdi>). بدون ثبت‌نام؛ ولی سقف گواهی Let's Encrypt بین همه‌ی کاربران این سرویس مشترک است و گاهی ممکن است رد شود. اگر رد شد سرویس دیگری را امتحان کن.","The name is built from the server IP (e.g. <bdi dir='ltr'>1-2-3-4.sslip.io</bdi>). No sign-up, but the Let's Encrypt certificate limit is shared by everyone using this service and it can occasionally refuse. If it does, try another service."),
    nip:L("نام دامنه از IP سرور ساخته می‌شود (مثل <bdi dir='ltr'>1-2-3-4.nip.io</bdi>). بدون ثبت‌نام؛ سقف گواهی Let's Encrypt بین همه‌ی کاربران این سرویس مشترک است. اگر رد شد sslip.io یا سرویس دیگری را امتحان کن.","The name is built from the server IP (e.g. <bdi dir='ltr'>1-2-3-4.nip.io</bdi>). No sign-up; the Let's Encrypt certificate limit is shared by everyone using this service. If it refuses, try sslip.io or another service."),
    duckdns:L("یک زیردامنه‌ی ثابت مثل <bdi dir='ltr'>name.duckdns.org</bdi>. در <bdi dir='ltr'>duckdns.org</bdi> حساب رایگان بساز، یک زیردامنه اضافه کن و توکن را از صفحه‌ی حساب اینجا بگذار؛ پنل خودش آن را به IP این سرور وصل می‌کند.","A fixed sub-domain such as <bdi dir='ltr'>name.duckdns.org</bdi>. Create a free account on <bdi dir='ltr'>duckdns.org</bdi>, add a sub-domain and paste the token from the account page; the panel points it to this server itself."),
    custom:L("هر سرویس wildcard-DNS که نام «IP-با-خط‌تیره.پسوند» را به همان IP حل کند. پنل قبل از درخواست گواهی بررسی می‌کند که نام واقعاً به این سرور اشاره کند.","Any wildcard-DNS service that resolves “IP-with-dashes.suffix” to that IP. Before asking for a certificate the panel checks that the name really points to this server."),
    own:L("یک رکورد A از دامنه‌ات به IP این سرور بزن (اگر Cloudflare داری روی «DNS only» بگذار). پنل قبل از درخواست گواهی همین را بررسی می‌کند.","Point an A record of your domain to this server's IP (with Cloudflare, set it to “DNS only”). The panel checks this before asking for the certificate.")};
  $("tlsProvNote").innerHTML=N[own?"own":pv]+"<br>"+(L("پورت 80 این سرور باید آزاد و از بیرون باز باشد (Let's Encrypt از آن تأیید می‌کند).","Port 80 of this server must be free and reachable from the internet (Let's Encrypt validates through it)."));
}
async function loadTls(init){
  let d; try{d=await api("/api/tls")}catch(e){return}
  tlsS=d; const c=d.cfg, m=d.cert||{}, j=d.job||{steps:[]};
  if(init){
    $("tlsOn").checked=!!c.on; $("tlsP1").value=(c.ports||[]).join(","); $("tlsP2").value=(c.tports||[]).join(","); $("tlsPerIp").value=c.perip; $("tlsStaging").checked=!!c.staging;
    $("tlsSrc").value=c.mode==="own"?"own":"free"; if(["sslip","nip","duckdns","custom"].includes(c.prov)) $("tlsProv").value=c.prov;
    $("tlsDom").value=c.mode==="own"?c.domain:""; $("tlsMail").value=c.email||""; $("tlsDuckName").value=c.duckname||""; $("tlsSuf").value=c.suffix||"";
    $("tlsDuckSet").innerText=c.duck?"(ذخیره شده)":""; tlsSrcUi();
  } else $("tlsOn").checked=!!c.on;
  const sv=Object.keys(d.svc||{}).filter(k=>!d.svc[k]).map(k=>k.replace("sshplus-",""));
  $("tlsStat").innerHTML=!c.on?'<span class="bdg wn">خاموش</span>':(d.up?'<span class="bdg ok">🟢 فعال</span>':'<span class="bdg er">🔴 سرویس بالا نیست</span> <span style="font-size:.75rem;color:var(--mu)" dir="ltr">'+esc(sv.join(", "))+'</span>')
    +(c.on?` <span class="bdg ok" dir="ltr">${esc((c.ports||[]).join(","))}</span> <span class="bdg wn" dir="ltr">${esc((c.tports||[]).join(","))}</span>`:"")
    +(!d.installed.stunnel?` <span class="bdg wn">${L("stunnel نصب نیست؛ با روشن‌کردن خودکار نصب می‌شود","stunnel is not installed; it is installed when you switch TLS on")}</span>`:"");
  const left=m.days, canRenew=!m.self&&(c.mode==="own"||c.mode==="free")&&!!c.domain;
  $("tlsRenewBtn").classList.toggle("hid",!canRenew);
  $("tlsCert").innerHTML=L(`دامنه: <b dir="ltr">${esc(c.domain||"—")}</b><br>گواهی برای: <b dir="ltr">${esc(m.cn||"—")}</b><br>صادرکننده: <span dir="ltr">${esc((m.issuer||"").replace(/^.*CN\s*=\s*/,"")||"—")}</span><br>انقضا: <span dir="ltr">${esc(m.end||"—")}</span>${left!=null?` <span style="color:${left<15?"var(--wn)":"var(--ok)"}">(${left} روز مانده)</span>`:""}<br>${m.self?'<span class="bdg wn">self-signed</span> برنامه‌ها باید «اجازه به گواهی نامعتبر» داشته باشند':(/staging|fake/i.test(m.issuer||"")?'<span class="bdg er">staging</span> گواهی آزمایشی است و برنامه‌ها نمی‌پذیرند':'<span class="bdg ok">معتبر / مورد اعتماد</span>')}`,
    `Domain: <b dir="ltr">${esc(c.domain||"—")}</b><br>Certificate for: <b dir="ltr">${esc(m.cn||"—")}</b><br>Issuer: <span dir="ltr">${esc((m.issuer||"").replace(/^.*CN\s*=\s*/,"")||"—")}</span><br>Expires: <span dir="ltr">${esc(m.end||"—")}</span>${left!=null?` <span style="color:${left<15?"var(--wn)":"var(--ok)"}">(${left} days left)</span>`:""}<br>${m.self?'<span class="bdg wn">self-signed</span> apps must allow an untrusted certificate':(/staging|fake/i.test(m.issuer||"")?'<span class="bdg er">staging</span> a test certificate: apps will not accept it':'<span class="bdg ok">valid / trusted</span>')}`);
  const run=!!j.run; $("tlsGo").disabled=run; $("tlsGo").innerText=run?"⏳ در حال دریافت...":"⚡ دریافت دامنه و گواهی";
  if(j.steps.length){
    const ic={run:"⏳",ok:"✅",err:"❌",warn:"⚠️"}, cl={err:"var(--er)",warn:"var(--wn)"};
    $("tlsLog").innerHTML=j.steps.map(x=>`<div><span>${ic[x.s]||""}</span> <span>${esc(x.m)}</span>${x.d?`<div style="font-size:.78rem;padding-inline-start:1.5rem;color:${cl[x.s]||"var(--mu)"};overflow-wrap:anywhere" dir="ltr">${esc(x.d)}</div>`:""}</div>`).join("")
      +(!run&&j.ok===true?`<div style="color:var(--ok);margin-top:.5rem"><b>${L("✔ دامنه و گواهی آماده شد: ","✔ Domain and certificate are ready: ")}<span dir="ltr">${esc(j.domain)}</span></b></div>`:"")
      +(!run&&j.ok===false?`<div style="color:var(--er);margin-top:.5rem"><b>${L("✖ ناموفق بود؛ چیزی تغییر نکرد.","✖ Failed; nothing was changed.")}</b></div>`:"");
  }
  if(run) setTimeout(()=>{if(!$("secL").classList.contains("hid")) loadTls(false)},2000); else if(tlsS._wasRun){tlsS._wasRun=false; load(1)}
  if(run) tlsS._wasRun=true;
}
async function tlsToggle(){
  const on=$("tlsOn").checked; $("tlsStat").innerHTML="⏳";
  const r=await api("/api/tls/save","POST",{on});
  if(!r.ok){alert(r.msg||"Error"); $("tlsOn").checked=!on}
  loadTls(true); load(1);
}
async function tlsPorts(){
  const r=await api("/api/tls/save","POST",{ports:lst($("tlsP1").value),tports:lst($("tlsP2").value),perip:$("tlsPerIp").value||0});
  if(!r.ok){alert(r.msg||"Error");return}
  alert(L("پورت‌ها ذخیره شد","Ports saved")+(r.dropped&&r.dropped.length?L("\nنادیده گرفته شد (تکراری/رزرو/مشغول): ","\nIgnored (duplicate/reserved/busy): ")+r.dropped.join(", "):""));
  loadTls(true); load(1);
}
async function tlsGo(){
  const own=$("tlsSrc").value==="own", b={mode:own?"own":"free",email:$("tlsMail").value.trim()};
  if(own){b.domain=$("tlsDom").value.trim(); if(!b.domain){alert("دامنه را وارد کن");return}}
  else{b.prov=$("tlsProv").value; b.duckname=$("tlsDuckName").value.trim(); b.duck=$("tlsDuckTok").value.trim(); b.suffix=$("tlsSuf").value.trim()}
  const r=await api("/api/tls/issue","POST",b);
  if(!r.ok){alert(r.msg||"Error");return}
  $("tlsDuckTok").value=""; tlsS._wasRun=true; loadTls(false);
}
async function tlsRenew(){
  if(!confirm("گواهی همین حالا از Let's Encrypt دوباره صادر شود؟ (تمدید خودکار هم هر روز بررسی می‌شود؛ این دکمه برای تمدید فوری است.)")) return;
  const r=await api("/api/tls/renew","POST",{});
  if(!r.ok){alert(r.msg||"Error");return}
  tlsS._wasRun=true; loadTls(false);
}
async function tlsStagingSave(){
  const r=await api("/api/tls/save","POST",{staging:$("tlsStaging").checked}); if(!r.ok) alert(r.msg||"Error"); loadTls(false);
}
async function tlsSelf(){
  if(!confirm("به گواهی self-signed برگردیم؟ دامنه‌ی فعلی پاک می‌شود.")) return;
  const r=await api("/api/tls/self","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadTls(true); load(1);
}
// ---- backup / restore
async function doBackup(){
  const pw=$("bkPass").value; if(pw.length<6){alert("پسفریز حداقل ۶ کاراکتر");return}
  const r=await fetch("/api/backup",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+tok},body:JSON.stringify({pass:pw})});
  if(!r.ok){const j=await r.json().catch(()=>({})); alert(j.msg||"Error"); return}
  const b=await r.blob(), a=document.createElement("a"), cd=r.headers.get("Content-Disposition")||"";
  a.href=URL.createObjectURL(b); a.download=(cd.match(/filename="([^"]+)"/)||[])[1]||"ckvpn.ckbk"; document.body.appendChild(a); a.click(); a.remove();
}
function doRestore(){
  const f=$("bkFile").files[0], pw=$("bkPass").value; if(!f){alert("فایل بکاپ را انتخاب کن");return} if(!pw){alert("پسفریز را وارد کن");return}
  if(!confirm("بازیابی تنظیمات و کاربران فعلی را بازنویسی می‌کند. ادامه؟")) return;
  const rd=new FileReader();
  rd.onload=async()=>{
    const b64=String(rd.result).split(",")[1]||"";
    const r=await api("/api/restore","POST",{data:b64,pass:pw});
    if(r.ok){alert("بازیابی انجام شد ("+r.users+" کاربر). پنل چند ثانیه دیگر ری‌استارت می‌شود؛ دوباره وارد شو.");setTimeout(()=>{lsDel("tok");location.reload()},5000)}else alert(r.msg||"Error");
  };
  rd.readAsDataURL(f);
}
// ---- Telegram
async function loadTg(){
  const d=await api("/api/telegram"); $("tgChat").value=d.chat||""; $("tgHour").value=d.hour??3;
  $("tgSet").innerText=d.set?"(ذخیره شده)":""; $("tgBp").innerText=d.bpass?"(ذخیره شده)":"";
  ["tunnel","quota","expiry","res","daily"].forEach(k=>$("tgA_"+k).checked=!!(d.alerts||{})[k]);
}
function tgBody(){const a={};["tunnel","quota","expiry","res","daily"].forEach(k=>a[k]=$("tgA_"+k).checked);return {token:$("tgToken").value,chat:$("tgChat").value,bpass:$("tgBpass").value,hour:$("tgHour").value,alerts:a}}
async function saveTg(){const r=await api("/api/telegram","POST",tgBody()); if(r.ok){$("tgToken").value="";$("tgBpass").value="";alert("ذخیره شد");loadTg()}else alert(r.msg||"Error")}
async function tgTest(){await saveTg(); const r=await api("/api/telegram/test","POST",{}); alert(r.ok?"پیام ارسال شد":"ارسال نشد: توکن/Chat ID یا دسترسی به تلگرام (مستقیم و از مسیر تانل) را بررسی کن")}
async function tgDetect(){
  await saveTg(); const r=await api("/api/telegram/detect","POST",{});
  if(!r.ok){alert(r.msg||"Error");return}
  if(!(r.chats||[]).length){alert("پیامی پیدا نشد. اول به ربات پیام /start بده و دوباره امتحان کن");return}
  $("tgChat").value=r.chats[r.chats.length-1].id; alert(L("Chat ID پیدا شد: ","Chat ID found: ")+r.chats.map(c=>c.id+" ("+c.name+")").join(", ")+L("\nذخیره را بزن.","\nPress Save."));
}
async function tgBackup(){const r=await api("/api/telegram/backup","POST",{}); alert(r.ok?"بکاپ به تلگرام ارسال شد":("ارسال نشد: "+(r.msg||"")))}
// ---- templates
let tpls=[];
async function loadTpl(){tpls=await api("/api/templates"); $("tplSel").innerHTML='<option value="">— بدون قالب —</option>'+tpls.map(t=>`<option value="${esc(t.name)}">${esc(t.name)}</option>`).join("")}
function applyTpl(){
  const t=tpls.find(x=>x.name===$("tplSel").value); if(!t) return;
  $("nd").value=t.d; $("nq").value=t.q; $("nl").value=t.l; $("nen").value=(t.en==="B"&&tnCfg.conf)?"B":"A"; $("nex").value=(t.tm==="tunnel"&&tnCfg.conf)?"B":"A"; $("ncx").value=t.cx||"both"; fillPorts();
}
async function saveTpl(){
  const name=prompt("نام قالب:"); if(!name) return;
  const r=await api("/api/template/save","POST",{name,d:$("nd").value,q:$("nq").value,l:$("nl").value,en:$("nen").value,tm:$("nex").value==="B"?"tunnel":"direct",cx:$("ncx").value});
  if(r.ok){await loadTpl();$("tplSel").value=name}else alert(r.msg||"Error");
}
async function delTpl(){const n=$("tplSel").value; if(!n||!confirm("قالب «"+n+"» حذف شود؟")) return; await api("/api/template/del","POST",{name:n}); loadTpl()}
// ---- bulk creation
async function doBulk(){
  const b={prefix:$("bu_pf").value.trim(),count:$("bu_n").value,start:$("bu_s").value,d:$("bu_d").value,q:$("bu_q").value,l:$("bu_l").value,en:$("bu_en").value,tm:$("bu_ex").value==="B"?"tunnel":"direct",cx:$("bu_cx").value,pw:$("bu_pw").value};
  if(!b.prefix){alert("پیشوند نام را وارد کن");return}
  if(!confirm(b.count+" اکانت با پیشوند "+b.prefix+" ساخته شود؟")) return;
  $("bkRes").innerHTML="⏳ در حال ساخت...";
  const r=await api("/api/user/bulk","POST",b);
  if(!r.ok){$("bkRes").innerHTML="";alert(r.msg||"Error");return}
  const host=location.hostname, lines=r.created.map(x=>x.u+"\t"+x.pw), txt="user\tpassword\n"+lines.join("\n");
  $("bkRes").innerHTML=`<div style="color:var(--ok);margin-bottom:.4rem">${L(`✅ ${r.created.length} اکانت ساخته شد`,`✅ ${r.created.length} accounts created`)}${r.errors.length?` · <span style="color:var(--er)">${r.errors.length} ${L("خطا","errors")}</span>`:""}</div>
    <textarea id="bkOut" rows="6" dir="ltr" readonly>${esc(txt)}</textarea>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap"><button class="btn btn-s" onclick="bulkCopy()">📋 کپی</button><button class="btn btn-s btn-o" onclick="bulkDl()">⬇️ دانلود CSV</button></div>
    ${r.errors.length?`<div style="font-size:.78rem;color:var(--er);margin-top:.4rem">${r.errors.map(e=>esc(e.u+": "+e.msg)).join("<br>")}</div>`:""}`;
  window._bulk=r.created; load(1);
}
function copyText(t){
  const ok=()=>alert("Copied!");
  const fb=()=>{try{const a=document.createElement("textarea"); a.value=t; a.style.cssText="position:fixed;opacity:0"; document.body.appendChild(a); a.focus(); a.select(); a.setSelectionRange(0,t.length); const r=document.execCommand("copy"); a.remove(); if(r){ok();return}}catch(e){} prompt("Copy:",t)};
  if(window.isSecureContext&&navigator.clipboard&&navigator.clipboard.writeText) navigator.clipboard.writeText(t).then(ok,fb); else fb();
}
function bulkCopy(){copyText($("bkOut").value)}
function bulkDl(){
  const rows=["user,password,host"].concat((window._bulk||[]).map(x=>x.u+","+x.pw+","+location.hostname));
  const a=document.createElement("a"); a.href=URL.createObjectURL(new Blob([rows.join("\n")],{type:"text/csv"})); a.download="ckvpn-accounts.csv"; document.body.appendChild(a); a.click(); a.remove();
}
// ---- subscription link + QR
let subUrl="", subSsh=[], subSshB=[], subTls="";
async function subU(u){
  const x=ul.find(i=>i.u===u); if(!x||!x.st){alert("لینک هنوز ساخته نشده؛ چند ثانیه بعد دوباره امتحان کن");return}
  subUrl=location.origin+"/s/"+x.st; subSsh=[]; subSshB=[]; subTls=""; $("subTlsBtn").classList.add("hid"); $("subTit").innerText=u; $("subLink").value=subUrl; $("subQr").innerHTML="⏳";
  try{const L2=await api("/api/sublinks?u="+encodeURIComponent(u)); subSsh=L2.ssh||[]; subSshB=L2.sshb||[]; subTls=L2.tlsinfo||""; $("subTlsBtn").classList.toggle("hid",!subTls); $("subLink").value=subUrl+"\n"+(subSsh[0]||"")}catch(e){}
  $("subBox").classList.remove("hid");
  try{const r=await fetch("/api/qr?u="+encodeURIComponent(u),{headers:{"Authorization":"Bearer "+tok}}); const t=await r.text(); $("subQr").innerHTML=t.indexOf("<svg")>=0?t:"<div style='color:#555;font-size:.8rem'>QR در دسترس نیست</div>"}catch(e){$("subQr").innerHTML=""}
  const sv=$("subQr").querySelector("svg"); if(sv){sv.setAttribute("width","100%");sv.removeAttribute("height")}
}
// ---- statistics
function fmtB(n){n=+n||0; const u=["B","KB","MB","GB","TB"]; let i=0; while(n>=1024&&i<4){n/=1024;i++} return (i?n.toFixed(i>2?2:1):n.toFixed(0))+" "+u[i]}
function cvs(id,h){const c=$(id), dpr=window.devicePixelRatio||1, w=c.clientWidth||300; c.width=w*dpr; c.height=h*dpr; c.style.height=h+"px"; const x=c.getContext("2d"); x.scale(dpr,dpr); x.direction="ltr"; x.textAlign="left"; return [x,w,h]}
function hours(x,w,h,cut,col){x.fillStyle=col; x.font="10px sans-serif"; for(let i=0;i<=4;i++){x.textAlign=i===0?"left":(i===4?"right":"center"); x.fillText(new Date((cut+i*21600)*1000).getHours()+":00",25+i*(w-30)/4,h-2)} x.textAlign="left"}
const NMC=["--pr","--wn","#a78bfa"];
async function captureUdp(){
  const B=$("capBtn"), lbl=B.innerText; B.disabled=true; B.innerText="… "+L("در حال ثبت (۸ ثانیه)","recording (8 s)"); $("capSum").innerText=""; $("capTbl").innerHTML="";
  let d; try{d=await api("/api/netmon/capture","POST",{secs:8})}catch(e){B.disabled=false;B.innerText=lbl;return}
  B.disabled=false; B.innerText=lbl;
  if(!d.ok){$("capSum").innerText=d.msg||"Error";return}
  const dn=d.dns||{out:0,in:0};
  $("capSum").innerHTML=`<div>${esc(L("DNS","DNS"))}: ${dn.out} ${esc(L("رفت","out"))} / ${dn.in} ${esc(L("برگشت","back"))}${dn.out&&!dn.in?` <span style="color:var(--wn)">⚠ ${esc(L("DNS جواب نمی‌گیرد","DNS gets no answer"))}</span>`:""}</div>`
   +(d.flows?`<div>${d.flows} ${esc(L("مقصد UDP","UDP destinations"))} · ${d.out} ${esc(L("بسته رفت","packets out"))} / ${d.in} ${esc(L("برگشت","back"))} · <span style="color:var(--${d.silent?"wn":"ok"})">${d.silent} ${esc(L("مقصد بدون هیچ جواب","destinations with no answer"))}</span></div>`:`<div style="color:var(--wn)">${esc(L("در این ۸ ثانیه هیچ بسته‌ی UDP (غیر از DNS) از سرور رد نشد: بازی UDP نمی‌فرستد یا پینگ را با ICMP می‌سنجد.","No UDP packet (apart from DNS) crossed the server in these 8 seconds: the game sends no UDP, or measures ping with ICMP."))}</div>`);
  $("capTbl").innerHTML=d.flows?`<tr><th>${L("مقصد","Destination")}</th><th>${L("پورت","Port")}</th><th>${L("رفت","Out")}</th><th>${L("برگشت","Back")}</th><th>${L("وضعیت","State")}</th></tr>`+d.rows.map(r=>`<tr><td dir="ltr">${esc(r.dst)}</td><td>${r.port}</td><td>${r.out}</td><td>${r.in}</td><td style="color:var(--${r.in?"ok":"wn"})">${esc(r.in?L("جواب می‌دهد","answers"):L("بدون جواب","no answer"))}</td></tr>`).join(""):"";
}
async function loadUdp(){
  let d; try{d=await api("/api/netmon/udp")}catch(e){return}
  if(!d.ok){$("udpSum").innerText=L("جدول اتصال‌های کرنل (conntrack) روی این سرور فعال نیست؛ از «ثبت ترافیک UDP» پایین استفاده کن.","The kernel connection table (conntrack) is not active on this server; use \"record UDP traffic\" below instead.");$("udpTbl").innerHTML="";return}
  $("udpSum").innerHTML=d.n?`${d.n} ${esc(L("جریان UDP","UDP flows"))} · <span style="color:${d.unreplied?"var(--wn)":"var(--ok)"}">${d.unreplied} ${esc(L("بدون جواب","without a reply"))}</span>`:esc(L("جریان UDP فعالی نیست.","No active UDP flows."));
  $("udpTbl").innerHTML=d.n?`<tr><th>${L("مقصد","Destination")}</th><th>${L("پورت","Port")}</th><th>${L("وضعیت","State")}</th><th>${L("ثانیه تا انقضا","TTL s")}</th></tr>`+d.rows.map(r=>`<tr><td dir="ltr">${esc(r.dst)}</td><td>${r.port}</td><td style="color:var(--${r.replied?"ok":"wn"})">${esc(r.replied?L("جواب می‌دهد","answers"):L("بدون جواب","no reply"))}</td><td>${r.ttl}</td></tr>`).join(""):"";
}
async function saveNet(){
  const r=await api("/api/netmon/save","POST",{on:$("nmOn").checked,targets:$("nmTg").value});
  if(!r.ok) alert(r.msg||"Error"); loadNet(true)
}
async function loadNet(keepForm){
  let d,s; try{d=await api("/api/netmon"); s=await api("/api/netmon/sessions")}catch(e){return}
  if(!keepForm||!$("nmTg").value){$("nmOn").checked=!!d.on; if(document.activeElement!==$("nmTg")) $("nmTg").value=(d.targets||[]).join(", ")}
  const st=stLast||{}, B=(ok,n)=>`<span class="bdg ${ok?"ok":"er"}">${n}</span>`;
  $("nmSvc").innerHTML=B(st.ssh,"OpenSSH")+" "+B(st.db,"Dropbear")+" "+(st.dbg===null||st.dbg===undefined?"":B(st.dbg,"Game Dropbear")+" ")+B(st.bv,"UDPGW")+` <span class="bdg ok">${esc(L("آنلاین","online"))}: ${st.on_tot||0}</span>`;
  const css=getComputedStyle(document.documentElement), C=n=>n[0]==="-"?(css.getPropertyValue(n).trim()||"#888"):n, now=Date.now()/1000, span=43200, cut=now-span;
  const tg=d.targets||[], sum=[];
  let [x,w,h]=cvs("cNm",120), [x2,w2,h2]=cvs("cNmL",70);
  const all=tg.flatMap(t=>(d.series[t]||[]).filter(r=>r[1]>=0).map(r=>r[1])), mx=Math.max(20,...all), X=(r,W)=>(r[0]-cut)/span*(W-30)+25;
  [[x,w,h],[x2,w2,h2]].forEach(([c,W,H])=>{c.fillStyle=C("--mu"); c.font="10px sans-serif"; c.textAlign="left"; c.fillText("-12h",25,H-3); c.textAlign="center"; c.fillText("-6h",25+(W-30)/2,H-3); c.textAlign="right"; c.fillText("now",W-5,H-3); c.textAlign="left"});
  x.fillText(mx.toFixed(0)+" ms",0,10); x2.fillText("100%",0,10);
  tg.forEach((t,i)=>{
    const pts=(d.series[t]||[]).filter(r=>r[0]>=cut), col=C(NMC[i%3]);
    x.strokeStyle=col; x.lineWidth=1.5; x.beginPath(); let go=false;
    pts.forEach(r=>{if(r[1]<0){go=false;return} const px=X(r,w), py=h-16-(r[1]/mx)*(h-30); if(!go){x.moveTo(px,py);go=true}else x.lineTo(px,py)}); x.stroke();
    x2.strokeStyle=col; x2.lineWidth=1.5; x2.beginPath(); pts.forEach((r,k)=>{const px=X(r,w2), py=h2-16-(Math.min(100,r[3])/100)*(h2-26); k?x2.lineTo(px,py):x2.moveTo(px,py)}); x2.stroke();
    const ok=pts.filter(r=>r[1]>=0), av=a=>a.length?a.reduce((p,q)=>p+q,0)/a.length:0, l=pts[pts.length-1];
    sum.push(`<div><span style="color:${col}">●</span> <b dir="ltr">${esc(t)}</b> — ${l?(l[1]<0?L("بدون پاسخ","no reply"):`RTT ${l[1]} ms · ${L("جیتر","jitter")} ${l[2]} ms · ${L("لاس","loss")} ${l[3]}%`):L("هنوز داده‌ای نیست","no data yet")}`+(ok.length?` <span style="color:var(--mu)">(${L("میانگین ۱۲ ساعت","12 h mean")}: RTT ${av(ok.map(r=>r[1])).toFixed(1)} ms · ${L("جیتر","jitter")} ${av(ok.map(r=>r[2])).toFixed(1)} ms · ${L("لاس","loss")} ${av(pts.map(r=>r[3])).toFixed(1)}%)</span>`:"")+`</div>`);
  });
  $("nmSum").innerHTML=d.on?sum.join(""):`<span style="color:var(--wn)">${L("پایش خاموش است؛ برای ثبت داده فعالش کن.","Monitoring is off; switch it on to record data.")}</span>`;
  $("nmSessSum").innerText=s.n?`${s.n} ${L("نشست","sessions")} · ${L("میانه RTT","median RTT")} ${s.median} ms · ${s.with_retrans} ${L("نشست با بازارسال","with retransmits")}`:L("نشست متصلی نیست.","No connected sessions.");
  $("nmSess").innerHTML=s.n?`<tr><th>${L("کاربر","User")}</th><th>IP</th><th>${L("پورت","Port")}</th><th>RTT (ms)</th><th>${L("نوسان","var")}</th><th>${L("بازارسال","retrans")}</th></tr>`+s.rows.map(r=>`<tr><td>${esc(r.user||"—")}</td><td dir="ltr">${esc(r.peer)}</td><td>${r.port}</td><td>${r.rtt}</td><td>${r.var}</td><td>${r.retrans}</td></tr>`).join(""):"";
}
async function loadHist(){
  let d; try{d=await api("/api/history")}catch(e){return}
  const S=d.s||[], now=Date.now()/1000, cut=now-86400, pts=S.filter(r=>r[0]>=cut);
  const css=getComputedStyle(document.documentElement), C=n=>css.getPropertyValue(n).trim()||"#888";
  // tunnel
  let [x,w,h]=cvs("cTun",130); const T=r=>(r[0]-cut)/86400*(w-30)+25;
  x.fillStyle=C("--mu"); x.font="10px sans-serif"; x.fillText("ms",0,10);
  const tun=pts.filter(r=>r[1]>=0), ups=tun.filter(r=>r[1]===1).length, mx=Math.max(20,...tun.map(r=>r[2]||0));
  tun.forEach(r=>{if(r[1]===0){x.fillStyle="rgba(239,68,68,.35)"; x.fillRect(T(r)-1,0,Math.max(2,(w-30)/1440),h-14)}});
  x.strokeStyle=C("--pr"); x.lineWidth=1.5; x.beginPath(); let st=false;
  tun.forEach(r=>{if(r[1]===1){const X=T(r),Y=h-16-(r[2]/mx)*(h-30); if(!st){x.moveTo(X,Y);st=true}else x.lineTo(X,Y)}else st=false}); x.stroke();
  hours(x,w,h,cut,C("--mu")); x.fillStyle=C("--mu"); x.fillText(mx.toFixed(0),0,22);
  $("hTunSum").innerText=tun.length?`دسترس‌پذیری ۲۴ ساعت: ${(100*ups/tun.length).toFixed(1)}٪ · میانگین تأخیر: ${(tun.filter(r=>r[1]===1).reduce((a,r)=>a+r[2],0)/Math.max(1,ups)).toFixed(0)} ms · ${tun.length-ups} نمونه قطع`:"تانلی تنظیم نشده یا هنوز نمونه‌ای ثبت نشده (هر دقیقه ثبت می‌شود).";
  // load
  [x,w,h]=cvs("cLoad",110); const L=(i,col)=>{x.strokeStyle=col; x.lineWidth=1.5; x.beginPath(); pts.forEach((r,k)=>{const X=(r[0]-cut)/86400*(w-30)+25, Y=h-16-(Math.min(100,r[i])/100)*(h-30); k?x.lineTo(X,Y):x.moveTo(X,Y)}); x.stroke()};
  x.fillStyle=C("--mu"); x.font="10px sans-serif"; x.fillText("100%",0,12); x.fillText("0",8,h-14); L(3,C("--pr")); L(4,C("--wn"));
  hours(x,w,h,cut,C("--mu"));
  // daily traffic
  const days=Object.keys(d.d||{}).sort(), tot=days.map(k=>Object.values(d.d[k]).reduce((a,b)=>a+b,0));
  [x,w,h]=cvs("cDay",150); const m2=Math.max(1,...tot), bw=(w-10)/Math.max(1,days.length);
  x.font="10px sans-serif"; days.forEach((k,i)=>{const bh=(tot[i]/m2)*(h-34); x.fillStyle=C("--pr"); x.fillRect(5+i*bw+3,h-18-bh,bw-6,bh); x.fillStyle=C("--mu"); x.fillText(k.slice(5),5+i*bw+2,h-4); if(tot[i]>0){x.fillStyle=C("--tx"); x.fillText(fmtB(tot[i]),5+i*bw+2,h-22-bh)}});
  if(!days.length){x.fillStyle=C("--mu"); x.fillText("هنوز داده‌ای ثبت نشده",10,20)}
  // top users (7 days)
  const agg={}; days.slice(-7).forEach(k=>Object.entries(d.d[k]).forEach(([u,b])=>agg[u]=(agg[u]||0)+b));
  const top=Object.entries(agg).sort((a,b)=>b[1]-a[1]).slice(0,10), mt=top.length?top[0][1]:1;
  $("hTop").innerHTML=top.length?`<table><tbody>${top.map(([u,b])=>`<tr><td><b>${esc(u)}</b></td><td style="width:55%"><div style="height:8px;border-radius:99px;background:#080c17"><div style="height:100%;width:${Math.max(2,100*b/mt)}%;border-radius:99px;background:var(--pr)"></div></div></td><td dir="ltr">${fmtB(b)}</td></tr>`).join("")}</tbody></table>`:"داده‌ای ثبت نشده";
}
async function tunTest(){const r=await api("/api/tunnel/test","POST",{}); alert(r.ok?("تانل سالم است. IP خروجی: "+r.ip):(r.msg||"Error")); loadTun()}
async function tunRestart(){const r=await api("/api/tunnel/restart","POST",{}); alert(r.ok?"ری‌استارت شد؛ چند ثانیه بعد وضعیت را ببین":(r.msg||"Error")); loadTun()}
async function tunExitUpdate(){
  if(!confirm(L("اسکریپت و قاعده‌های سرور مقصد با نسخه‌ی فعلی پنل دوباره نوشته شود؟ تانل حذف نمی‌شود و ممکن است چند ثانیه اتصال‌های ورودی از سرور ۲ قطع شود.","Rewrite the exit server's script and rules with this panel version? The tunnel is not removed; entries via server 2 may drop for a few seconds."))) return;
  const r=await api("/api/tunnel/exit-update","POST",{});
  alert(r.ok?L("سرور مقصد به‌روزرسانی شد.","Exit server updated.")+((r.skipped||[]).length?"\n"+L("پورت‌های ردشده (روی سرور مقصد مشغول): ","Skipped ports (busy on the exit server): ")+r.skipped.join(", "):""):(r.msg||"Error"));
  loadTun();
}
async function tunRemove(){
  if(!confirm("تانل حذف شود؟ اکانت‌های تانل به «مستقیم» تبدیل می‌شوند."))return;
  const r=await api("/api/tunnel/remove","POST",{});
  alert(r.ok?("تانل حذف شد. اکانت‌های تبدیل‌شده به مستقیم: "+(r.converted||0)):(r.msg||"Error")); load(1); loadTun();
}
if(LANG==="en") setLang("en",true); else{document.documentElement.lang="fa";document.documentElement.dir="rtl";document.querySelectorAll(".langBtn").forEach(b=>b.textContent="EN")}
if(tok){$("lBox").classList.add("hid");load(1);loadTpl().catch(()=>{})}
const LIVE_MS=5000;                                    // every tab that shows live numbers (users, Snell, AmneziaWG, Reality) redraws every 5 s
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid"))load(0)},LIVE_MS);
// ---- one CK Client link for the chosen accounts
async function loadCk(){
  const [rl,sn,bl,aw,wg,hy,cp]=await Promise.all([api("/api/reality"),api("/api/snell"),api("/api/bundles"),api("/api/awg"),api("/api/wgu"),api("/api/hy2"),api("/api/ckports")]);
  { const keep=new Set([...document.querySelectorAll("#ckPorts input:checked")].map(i=>i.value)), ps=(cp&&cp.ports)||[];
    $("ckPortsBox").classList.toggle("hid",!ps.length);
    $("ckPorts").innerHTML=ps.map(x=>`<label style="display:flex;gap:.3rem;align-items:center;margin:0;color:var(--tx)"><input type="checkbox" style="width:auto;margin:0" value="${x.p}"${keep.has(String(x.p))?" checked":""}><bdi dir="ltr">${x.p}</bdi> <span style="color:var(--mu);font-size:.72rem">${esc(x.k)}</span></label>`).join("") }
  const sel=new Set([...document.querySelectorAll("#ckPick input:checked")].map(i=>i.dataset.k));
  const COLS=[["ssh","SSH"],["rl","Reality"],["snell","Snell"],["hy2","Hysteria 2"],["awg","AmneziaWG"],["wgu","WireGuard"]];
  const has={ssh:new Set((ul||[]).map(x=>x.u)),rl:new Set(((rl&&rl.peers)||[]).map(x=>x.u)),snell:new Set(((sn&&sn.accts)||[]).map(x=>x.u)),hy2:new Set(((hy&&hy.peers)||[]).map(x=>x.u)),awg:new Set(((aw&&aw.peers)||[]).map(x=>x.u)),wgu:new Set(((wg&&wg.peers)||[]).map(x=>x.u))};
  const names=[...new Set(COLS.flatMap(([t])=>[...has[t]]))].sort((a,b)=>a.localeCompare(b));
  const ckTable=()=>!names.length?`<div style="color:var(--mu)">${esc(L("هنوز اکانتی نیست.","No accounts yet."))}</div>`:
    `<div style="overflow-x:auto"><table style="width:100%;border-collapse:collapse;font-size:.8rem"><tr><th style="text-align:start;vertical-align:bottom">${esc(L("کاربر","User"))}</th>`
    +COLS.map(([t,n])=>`<th style="padding:.3rem .2rem;vertical-align:bottom;white-space:nowrap">${esc(n)}<div><button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem;margin:0 .1rem" onclick="ckCol('${t}',true)">${esc(L("همه","All"))}</button><button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem;margin:0 .1rem" onclick="ckCol('${t}',false)">${esc(L("هیچ","None"))}</button></div></th>`).join("")+"</tr>"
    +names.map(u=>`<tr style="border-top:1px solid var(--bd)"><td style="padding:.35rem .2rem;white-space:nowrap"><b>${esc(u)}</b> <button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem" data-u="${esc(u)}" onclick="ckRow(this.dataset.u,true)">${esc(L("همه","All"))}</button><button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem;margin-inline-start:.15rem" data-u="${esc(u)}" onclick="ckRow(this.dataset.u,false)">${esc(L("هیچ","None"))}</button></td>`
      +COLS.map(([t])=>{const k=t+"|"+u; return `<td style="text-align:center">${has[t].has(u)?`<input type="checkbox" style="width:auto;margin:0" data-t="${t}" data-u="${esc(u)}" data-k="${esc(k)}" ${sel.has(k)?"checked":""}>`:`<span style="color:var(--mu)">—</span>`}</td>`}).join("")+"</tr>").join("")+"</table></div>";
  $("ckPick").innerHTML=ckTable();
  $("ckList").innerHTML=((bl&&bl.list)||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse">`+bl.list.map(b=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(b.name)}</b> · ${b.n}</td><td style="white-space:nowrap"><button class="btn btn-s" data-t="${esc(b.tok)}" onclick="ckShow(this.dataset.t)">${esc(L("لینک","Link"))}</button> <button class="btn btn-s btn-e" data-t="${esc(b.tok)}" onclick="ckDel(this.dataset.t)">${esc(L("حذف","Del"))}</button></td></tr>`).join("")+"</table>":`<div style="color:var(--mu)">${esc(L("هنوز لینکی نساخته‌ای.","No links yet."))}</div>`;
}
function ckCol(t,on){document.querySelectorAll("#ckPick input[data-t=\""+t+"\"]").forEach(i=>i.checked=on)}
function ckRow(u,on){document.querySelectorAll("#ckPick input").forEach(i=>{if(i.dataset.u===u)i.checked=on})}
function ckAll(on){document.querySelectorAll("#ckPick input").forEach(i=>i.checked=on)}
function ckShow(tok){ckShowAll([["",tok]])}
async function ckMake(){
  const pt=[...document.querySelectorAll("#ckPorts input:checked")].map(i=>+i.value);
  const all=[...document.querySelectorAll("#ckPick input:checked")].map(i=>({t:i.dataset.t,u:i.dataset.u,...(i.dataset.t==="ssh"&&pt.length?{ports:pt}:{})}));
  const main=all.filter(i=>i.t!=="awg"&&i.t!=="wgu"), awg=all.filter(i=>i.t==="awg"||i.t==="wgu"); if(!all.length){alert(L("حداقل یک اکانت را تیک بزن.","Tick at least one account."));return}
  const out=[], bad=[];
  if(main.length){const r=await api("/api/bundle","POST",{name:$("ckName").value,items:main}); if(r.ok) out.push([L("همهٔ اکانت‌ها","All accounts")+" ("+main.length+")",r.tok]); else bad.push(r.msg||"Error")}
  for(const a of awg){const r=await api("/api/bundle","POST",{name:(a.t==="wgu"?"WG-":"AWG-")+a.u,items:[a]}); if(r.ok) out.push([(a.t==="wgu"?"WireGuard · ":"AmneziaWG · ")+a.u,r.tok]); else bad.push(a.u+": "+(r.msg||"Error"))}
  await loadCk(); ckShowAll(out); if(bad.length) alert(bad.join("\n"))
}
function ckShowAll(rows){
  $("ckLinkBox").style.display="block"; $("ckCopied").innerText="";
  $("ckOut").innerHTML=rows.map(([n,t])=>`<div style="margin:.3rem 0"><div style="font-size:.76rem;color:var(--mu)">${esc(n)}</div><div style="display:flex;gap:.4rem"><input readonly value="${esc(location.origin+"/s/"+t)}" style="flex:1;direction:ltr;text-align:left;font-size:.72rem" onclick="this.select()"><button class="btn btn-s" onclick="ckCopyIn(this)">📋</button></div></div>`).join("")
}
function ckCopyIn(b){const i=b.previousElementSibling; i.select(); let ok=false; try{ok=document.execCommand("copy")}catch(x){} $("ckCopied").innerText=ok?L("لینک کپی شد.","Link copied."):L("Ctrl+C بزن.","Press Ctrl+C.")}
async function ckDel(tok){ if(!confirm(L("این لینک حذف شود؟ CK Client هایی که آن را وارد کرده‌اند دیگر به‌روز نمی‌شوند.","Delete this link? Clients that already imported it keep their profiles."))) return; await api("/api/bundle/del","POST",{tok}); $("ckLinkBox").style.display="none"; loadCk() }
// ---- Telegram MTProto (Telemt)
let mtPoll=null;
async function loadMtp(live){
  const d=await api("/api/mtp"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?"telemt":L("نشده","no")),(d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (TCP ","running (TCP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.domain) st.push(L("دامنهٔ پوششی: ","Cover domain: ")+d.domain);
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت TCP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the TCP port was opened. Open it in your provider's firewall too."));
  $("mtStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("mtJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("mtInst").disabled=!!j.run; $("mtInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره (آخرین نسخه)","Reinstall (latest)"):L("نصب Telemt","Install Telemt"));
  $("mtTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی خودکار","Enable (automatic)");
  if(!live){ if(document.activeElement!==$("mtPort")) $("mtPort").value=d.on?d.port:""; if(document.activeElement!==$("mtDom")) $("mtDom").value=d.on?d.domain:"" }
  window._mtUsers=d.users||[];
  $("mtUsers").innerHTML=(d.users||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>IP</td><td></td></tr>`
    +d.users.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}</td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.ips.length}/${a.lim>0?a.lim:"∞"}${a.ips.length?"<br><span style='color:var(--mu);font-size:.7rem'>"+a.ips.map(esc).join(", ")+"</span>":""}</td><td style="white-space:nowrap">${acts("mtp",a.u)}</td></tr>`).join("")+"</table>"
    :`<div style="color:var(--mu);font-size:.78rem">${esc(L("هنوز اکانتی نیست. از تب کاربران، نوع «MTProto تلگرام» را انتخاب و بساز.","No accounts yet. Create one from the Users tab with the type “Telegram MTProto”."))}</div>`;
  if(j.run&&!mtPoll) mtPoll=setInterval(loadMtp,3000);
  if(!j.run&&mtPoll){clearInterval(mtPoll); mtPoll=null}
}
async function mtpInstall(){
  if(!confirm(L("آخرین نسخهٔ Telemt از GitHub رسمی پروژه دانلود می‌شود (پروژه چک‌سام منتشر نمی‌کند، پس راستی‌آزمایی نمی‌شود). سرویس‌های دیگر دست نمی‌خورند. ادامه؟","The latest Telemt is downloaded from the project's official GitHub (the project publishes no checksum, so it is not verified). Other services are not touched. Continue?"))) return;
  await api("/api/mtp/install","POST",{}); loadMtp()
}
async function mtpToggle(){
  const d=await api("/api/mtp");
  const r=await api("/api/mtp","POST",{on:!d.on,port:$("mtPort").value,domain:$("mtDom").value}); if(!r.ok) alert(r.msg||"Error"); loadMtp()
}
function mtpEdit(u){
  const a=(window._mtUsers||[]).find(x=>x.u===u); if(!a) return;
  $("mtEu").value=u; $("mtETit").innerText=L("ویرایش اکانت MTProto: ","Edit MTProto account: ")+u; $("mtEq").value=a.q; $("mtEl").value=a.lim; $("mtEd").value=""; $("mtEnever").checked=false; $("mtErst").checked=false; $("mtEsec").checked=false;
  $("mtEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":""); $("mtEdit").classList.remove("hid")
}
async function mtpSave(){
  const r=await api("/api/mtp/user","POST",{edit:1,u:$("mtEu").value,q:$("mtEq").value,l:$("mtEl").value,d:$("mtEd").value||"0",rst:$("mtErst").checked,never:$("mtEnever").checked,newsecret:$("mtEsec").checked});
  if(!r.ok){alert(r.msg||"Error");return} $("mtEdit").classList.add("hid"); loadMtp()
}
async function mtpDel(u){ if(!confirm(L("حذف اکانت MTProto ","Delete MTProto account ")+u+"؟")) return; await api("/api/mtp/user/del","POST",{u}); loadMtp() }
// the Snell / AmneziaWG / Reality tabs refresh themselves while they are open (tables and status only: the form fields are left alone)
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!document.hidden){ if(!$("secN").classList.contains("hid")) loadSnell(true); else if(!$("secW").classList.contains("hid")) loadAwg(true); else if(!$("secR").classList.contains("hid")) loadRl(true); else if(!$("secM").classList.contains("hid")) loadMtp(true) }},LIVE_MS);
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!$("secT").classList.contains("hid"))loadTun()},2000);
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!$("secH").classList.contains("hid"))loadHist()},60000);
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!$("secH").classList.contains("hid"))loadUdp()},3000);
