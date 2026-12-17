# ClapCat 👏😼🐶

> A meme cat or dog pops up at the bottom of your Mac's screen and gives you a sarcastic clap,
> then freeze frame, dramatic zoom, deal-with-it shades. Bind it to a shortcut, or run it after your build.
> macOS 14+, Swift, no dependencies.

هر بار که اجراش کنی، یا گربه‌ی سیاهِ میم clap cat (با همون نیش‌خند آدمیزادی) یا چی‌واوای ایستاده از پایین صفحه میاد بالا و برات دستِ تمسخرآمیز می‌زنه. اجراها یکی‌درمیون گربه و سگ هستن.
آخرش تصویر فریز می‌شه، با یه «بووم» روی صورتش زوم می‌کنه و عینک پیکسلی «deal with it» دقیقاً روی چشم‌هاش می‌افته.

- انیمیشن‌ها خود گیف‌های میم هستن و پس‌زمینه‌شون با Vision خود macOS خودکار حذف می‌شه (مثل «Lift subject» توی Photos). دورشون هم یه حاشیه‌ی سفید استیکری اضافه می‌شه.
- محل چشم‌ها هم با Vision پیدا می‌شه، برای همین عینک درست روی چشم‌ها می‌شینه.
- صدای دست، اکوی سالن خالی، بووم و صدای ۸-بیتی همه با کد ساخته می‌شن.
- بالای صفحه یه کپشن میم با فونت Impact هست (مثلاً `WORKS ON MY MACHINE` یا `فقط ۴۷ بار بیلد گرفتی`) و پایینش زیرنویس `[sarcastic clapping]`.
- پنجره‌اش شفافه و کلیک ازش رد می‌شه.

نیاز به macOS 14 یا جدیدتر داره.

## ساختن و نصب

```bash
./fetch-memes.sh                     # گیف‌ها رو از Giphy دانلود می‌کنه (توی ریپو نیستن)
./build.sh
cp -R build/ClapCat.app ~/Applications/
```

برای `build.sh` فقط Xcode Command Line Tools لازمه (`xcode-select --install`).

دفعه‌ی اول، حذف پس‌زمینه‌ی گیف‌ها چند ثانیه طول می‌کشه. بعد از اون نتیجه کش می‌شه (`~/Library/Caches/ClapCat`).

## اجرا

```bash
./clapcat                         # یکی‌درمیون گربه و سگ، با یه متلک تصادفی
./clapcat "works on my machine"   # کپشن دلخواه
./clapcat --cat                   # فقط گربه
./clapcat --dog                   # فقط سگ
./clapcat --loops 6               # دست زدن طولانی‌تر
./clapcat --mute --no-text --no-shades
```

## میان‌بُر کیبورد (با اپ Shortcuts)

1. اپ **Shortcuts** رو باز کن و یه میان‌بُر جدید بساز (⌘N).
2. اکشن **Run Shell Script** رو اضافه کن و این رو توش بنویس:
   ```bash
   open -na ClapCat
   ```
   برای کپشن دلخواه: `open -na ClapCat --args "LGTM (didn't read it)"`
3. از پنل کناری (ⓘ) گزینه‌ی **Add Keyboard Shortcut** رو بزن و یه کلید ترکیبی بده، مثلاً ⌃⌥⌘C.

اگه Run Shell Script اجرا نشد، توی Shortcuts › Settings › Advanced گزینه‌ی **Allow Running Scripts** رو روشن کن.
اگه دو تا میان‌بُر جدا برای گربه و سگ می‌خوای، از `--args --cat` و `--args --dog` استفاده کن.

## اضافه کردن میم‌های خودت

فایل GIF، WebP، MP4 یا MOV رو بنداز توی این پوشه:

```
~/Library/Application Support/ClapCat/memes/
```

اسمش رو با `cat-` یا `dog-` شروع کن (مثلاً `dog-3.gif`) تا توی چرخه‌ی یکی‌درمیون حساب بشه. هر اسم دیگه‌ای هم یه «حیوون» جدید حساب می‌شه.

لحظه‌ی دست زدن خودکار تشخیص داده می‌شه. اگه دقیق نبود، کنار فایل یه JSON هم‌اسم بذار:

```json
{ "from": 1, "to": 12, "clapFrames": [5], "freeze": 2 }
```

- `from` و `to`: کدوم فریم‌ها تکرار بشن (پیش‌فرض: کل گیف).
- `clapFrames`: فریم‌هایی که دست‌ها به هم می‌خورن (همون‌جا صدای دست پخش می‌شه).
- `freeze`: فریمی که آخرش روش فریز می‌کنه و عینک می‌افته.
- `loops`: چند بار تکرار بشه.

## بعد از بیلد (یا بعد از بیلدِ همکارت 😏)

```bash
npm run build && clapcat "wow. it compiled."
```

برای اینکه `clapcat` همه‌جا کار کنه:

```bash
ln -s "$PWD/clapcat" /usr/local/bin/clapcat
```

## منبع گیف‌ها

گیف‌ها مال سازنده‌هاشون روی Giphy هستن (exSHOHRUH، MRPERAK، hakimdoski10). برای همین توی ریپو نیستن و `fetch-memes.sh` اون‌ها رو مستقیم از Giphy دانلود می‌کنه. فقط تنظیماتشون (`memes/*.json`) توی ریپو هست.

## لایسنس

کد تحت لایسنس [MIT](LICENSE) منتشر شده. این لایسنس شامل گیف‌ها نمی‌شه، چون مال سازنده‌هاشون هستن.
