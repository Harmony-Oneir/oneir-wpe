# oneir-wpe

WPE WebKit OpenHarmony 7.0, x86_64. Стенд oneir: Lenovo с Intel HD 620.

Эта часть живёт отдельно от дерева OpenHarmony. Здесь лежат исходники
движка и всех его зависимостей, наши правки к ним, скрипты сборки,
площадка вывода и приложение. В дерево OpenHarmony отсюда идут только
готовые файлы и цели в BUILD.gn.

Основа — прежняя работа в `/mnt/ohos/wpe` (сборка arkvm, OpenHarmony
6.1). Её версии и разобранные ловушки переносим сюда, но собираем
заново, по этапам, под oneir.

## Как устроена работа

1. На маке: скачать свёртки, импортировать в `third_party/`, отправить в git.
2. На Linux: клонировать, править, собирать, заливать на стенд.

Каждая библиотека импортируется отдельным коммитом «Импорт <имя> <версия>»
и дальше не правится. Наши изменения лежат набором патчей в
`patches/<имя>/`, а сборка идёт из рабочей копии `build/src/<имя>`:
выпуск плюс патчи. Как править — в `patches/README.md`.

## Этапы

| № | Этап | Что получается | Состояние |
|---|------|----------------|-----------|
| 1 | Исходники | `third_party/`, `sources.sha256` | готово |
| 2 | Образ для сборки | docker-образ с clang 18, meson, cmake | готово |
| 3 | Цепочка сборки | cross-файл meson, cmake toolchain, libc++ 18 | готово |
| 4 | Зависимости | glib, soup, icu, шрифты, … в `stage/` | готово, кроме media |
| 5 | Движок | `libWPEWebKit-2.0`, WPEWebProcess, WPENetworkProcess | в работе |
| 6 | GL на стенде | Mesa zink поверх anv, обёртка EGL с GL→Vulkan | — |
| 7 | Площадка вывода | `libWPEPlatformOHOS.so` | — |
| 8 | Укладка на стенд | только нужное для работы, через hdc | — |
| 9 | Приложение | HAP с XComponent, подписанный ключом oneir | — |

## Устройство каталога

```
wpe.sh            точка входа: ./wpe.sh без доводов — список команд
config.sh         пути: пакет разработчика, дерево oneir, имя образа
docker/           Dockerfile образа для сборки
toolchain/shim/   подкладки под изъяны заголовков пакета разработчика
sources.list      что берём: группа, имя, версия, адрес
sources.sha256    контрольные суммы свёрток
scripts/          скрипты этапов
third_party/      чистые выпуски, по каталогу на библиотеку
patches/          наши правки к ним, по каталогу на библиотеку
build/src/        рабочие копии: выпуск + патчи (не в git)
build/ stage/     сборка и промежуточный корень (не в git)
```

## Этап 1. Исходники

### Диск на маке

Файловая система мака по умолчанию не различает регистр. Если в
исходниках есть `Foo.h` и `foo.h`, один файл затрёт другой. Скрипт
проверяет каждую свёртку и останавливается, если встретит такое. Если
остановился, создайте отдельный том: Дисковая утилита → «+» → APFS
(чувствительный к регистру) и держите репозиторий там.

### Импорт

```sh
cd oneir-wpe
git init
git add . && git commit -m "Каркас: список исходников и импорт"

scripts/import.sh --list ~/Downloads     # что скачано, чего нет
scripts/import.sh ~/Downloads            # импортировать всё найденное
scripts/import.sh ~/Downloads glib       # или по одной
```

Скрипт ищет в папке файлы по именам из `sources.list`. Для каждого
найденного он:

- сверяет сумму с `sources.sha256`, а если суммы нет — записывает её;
- проверяет имена на совпадение без учёта регистра;
- распаковывает в `third_party/<имя>/`, без верхнего каталога свёртки;
- делает коммит.

В конце скрипт перечисляет, каких свёрток не нашёл, с адресами.

Если свёртки нет, но рядом лежит уже распакованная папка (например
`wpewebkit-2.54.0`), скрипт возьмёт папку. Сумму в этом случае проверить
нельзя, и на диске без учёта регистра папка могла распаковаться с
потерями. Надёжнее держать свёртку.

Из LLVM берутся только `runtimes`, `cmake`, `libcxx`, `libcxxabi`,
`libunwind` и `llvm/cmake`, без тестов. Целиком LLVM — около 2 ГБ, а
GitHub не принимает файлы больше 100 МБ.

### Отправка

```sh
git remote add origin git@github.com:<you>/oneir-wpe.git
git push -u origin main
```

### На Linux

```sh
cd /mnt/ohos
git clone git@github.com:<you>/oneir-wpe.git
```

## Этап 2. Образ для сборки

Собирается на Linux-машине, где лежат пакет разработчика и дерево oneir.

```sh
cd /mnt/ohos/oneir-wpe
chmod +x wpe.sh
./wpe.sh image      # собрать образ oneir-wpe-build
./wpe.sh check      # проверить, что всё на месте
```

Пути берутся из `config.sh`, любой можно переопределить при запуске:

| Переменная | По умолчанию | Что это |
|------------|--------------|---------|
| `NDK`  | `/mnt/ohos/OpenHarmony-6.1-Release/prebuilts/ohos-sdk/linux/26.0.0/native` | пакет разработчика, API 26 |
| `TREE` | `/mnt/ohos/OpenHarmont7` | дерево oneir, только для чтения |
| `IMAGE`| `oneir-wpe-build` | имя образа |

В контейнер эти каталоги подключаются под теми же путями, что и снаружи.
Тогда пути, которые сборка вшивает в файлы `.pc` и в журналы, одинаковы
внутри и снаружи. Пакет разработчика и дерево подключаются только для
чтения: сборка в них ничего не пишет.

Если `./wpe.sh check` пишет «Всё на месте», этап 2 закончен.

## Этап 3. Цепочка сборки и libc++ 18

```sh
./wpe.sh toolchain         # описания перекрёстной сборки в build/toolchain/
./wpe.sh libcxx            # libc++ 18 в stage/libcxx18
./wpe.sh toolchain-check   # «привет» на C и C++23
./wpe.sh smoke             # запустить «привет» на стенде через hdc
```

Компилятор — clang 18 из образа, цель `x86_64-linux-ohos`, sysroot из
пакета разработчика. Что подставляется и почему:

- **Каталог времени исполнения** (`build/toolchain/clang-rt`): заголовки
  clang 18 и `libclang_rt.builtins.a` из пакета разработчика.
- **Пустые `crtbegin*.o`/`crtend*.o`** (`build/toolchain/crt`): clang ищет
  их по имени, а musl в OpenHarmony обходится `.init_array`.
- **Своя libc++ 18.** Ключ `-stdlib=libc++` для этой цели подставляет
  libc++ OpenHarmony 15-й версии, а WebKit 2.54 требует C++23. Поэтому
  везде стоят `-nostdinc++ -nostdlib++`, а наши библиотеки названы прямо.
  Каталог `$NDK/llvm/lib/x86_64-linux-ohos` в путях поиска намеренно
  отсутствует: в нём лежит их `libc++_shared.so`.
- **libc++ ставится в `stage/libcxx18`**, а не в `stage/root/system`: в
  `/system/lib64` на устройстве уже есть `libc++.so` OpenHarmony.
- **Подкладка `toolchain/shim/linux/socket.h`.** Заголовки ядра в пакете
  взяты из набора для Android и повторно объявляют `sockaddr_storage`.

Порождённые файлы (`build/toolchain/`):

| Файл | Для чего |
|------|----------|
| `ohos-bootstrap.toolchain.cmake` | libc++ (без нашей libc++ и stage) |
| `ohos.toolchain.cmake` | остальное на CMake |
| `ohos.cross` | Meson |
| `autotools.env` | сборки на configure |

`./wpe.sh smoke` запускает «привет» во временном каталоге на стенде
(`/data/local/tmp`) и убирает за собой; в `/system` ничего не пишет. Адрес
стенда, путь к hdc и его библиотеки берутся из `config.sh` (`HDC_TARGET`,
`HDC`, `LIBS`); относительные пути считаются от дерева oneir.

## Этап 4. Зависимости

Собираются по группам из `sources.list`, в `stage/root/system` — так, будто
живут в `/system` на устройстве.

```sh
./wpe.sh deps base        # одна группа
./wpe.sh deps glib        # одна библиотека
./wpe.sh deps             # все готовые группы по порядку
./wpe.sh deps-check       # собрать проверки против stage/
./wpe.sh smoke            # запустить проверки на стенде
```

Каждая библиотека собирается из рабочей копии `build/src/<имя>` (выпуск +
патчи) в `build/obj/<имя>`, журнал — `build/logs/<имя>.log`. Метка
`build/stamps/<имя>` помнит, с какими патчами и доводами библиотека собрана:
если они изменились, библиотека пересобирается сама. Пересобрать вручную —
`FORCE=1 ./wpe.sh deps <имя>`.

Meson запускается с `--wrap-mode=nodownload`: во время сборки ничего не
качается, всё лежит в `third_party/`.

| Группа | Библиотеки | Состояние |
|--------|------------|-----------|
| base | описание zlib, libffi, pcre2 (статически), proxy-libintl, glib | готово |
| graphics | libxkbcommon, libepoxy, libpng, libjpeg-turbo, libwebp (картинки статически) | готово |
| fonts | icu (в два захода), freetype, harfbuzz, expat (статически), fontconfig | готово |
| data | libxml2, sqlite (статически) | готово |
| net | libtasn1, libgpg-error, libgcrypt, openssl (статически), nghttp2 (статически), libpsl, libsoup, glib-networking | готово |

Заметки для укладки на стенд (этап 8):

- **libz.so.** gio тянет `libz.so`, а в образе oneir zlib есть только как
  `/system/lib64/chipset-sdk-sp/libshared_libz.z.so`, без ссылки `libz.so`.
  Ссылку надо добавить в образ (в дереве у `shared_libz` она объявлена как
  `symlink_target_name`, но в список файлов oneir не попала).
- **libintl.so.8** — заглушка proxy-libintl, ставится вместе с glib.
- **libEGL.so.1, libGLESv2.so.2.** epoxy ищет EGL и GLES по именам с
  номером, а в образе есть только `libEGL.so` и `libGLESv3.so`. Нужны
  ссылки. Сам EGL заработает только после этапа 6 (Mesa zink).
- **Раскладки клавиатуры.** xkbcommon собран без данных xkeyboard-config,
  на устройстве их нет. Понадобятся площадке вывода (этап 7) — решим там.

- **ICU.** Свои `libicuuc.so.74`, `libicui18n.so.74`, `libicudata.so.74`
  (данные — около 30 МБ). Переходник `/system/lib64/libicu.so` OpenHarmony
  отдаёт лишь часть ICU, а WebKit нужны языковые правила сравнения,
  приведения регистра и поиска.
- **fontconfig** собран с каталогом шрифтов `/system/fonts`. Кэш по
  умолчанию — `/system/var/cache/fontconfig`, на устройстве он только для
  чтения; приложению зададим свой (`XDG_CACHE_HOME`) на этапе 9.

- **Защищённые соединения.** glib-networking ставит дополнение gio
  `/system/lib64/gio/modules/libgioopenssl.so`; без него libsoup не умеет
  HTTPS. OpenSSL ищет удостоверения в `/system/etc/ssl` (`cert.pem`,
  `certs/`); в образе oneir сейчас есть `certs/cacert.pem` — нужен
  `cert.pem` или `SSL_CERT_FILE`.
- **DNS** на oneir штатный (netsysnative), своего распорядителя, как в
  arkvm, не нужно.

Meson в образе закреплён на 1.12.1: в 1.13.1 при перекрёстной сборке он
отдаёт сборщику связей пустой `-rpath`, и harfbuzz не собирается. Версия
meson входит в метку сборки, так что после смены образа библиотеки на meson
пересоберутся сами.

Своё описание `zlib.pc`: zlib берём из пакета разработчика, но описания для
pkg-config там нет, а libpng, freetype, libsoup и WebKit спрашивают именно
его. `deps base` пишет его в `stage/root/system/lib64/pkgconfig/`.

## Этап 5. Движок

```sh
CONFIGURE_ONLY=1 ./wpe.sh engine   # только настройка — минуты
./wpe.sh engine                    # настройка и сборка — пара часов
```

WPE WebKit собирается из `build/src/wpewebkit` (выпуск + `patches/wpewebkit`)
в `build/obj/wpewebkit`, журнал — `build/logs/wpewebkit.log`. Каталог сборки
не стирается: прерванная сборка при повторном запуске продолжается с места
остановки. Настройка (cmake) повторяется, только если изменились патчи или
переключатели. С чистого листа — `FRESH=1 ./wpe.sh engine`.

Первая сборка — без звука и видео (`ENABLE_VIDEO=OFF`, `USE_GSTREAMER=OFF`):
так быстрее увидеть страницу. Их включит группа `media`. Остальные
переключатели — в `scripts/build-engine.sh`, у каждого написано, зачем.

Программы машины сборки CMake должен брать из образа, а не из
`stage/root/system/bin`: там сборки под OpenHarmony (glib-compile-resources,
xmllint, icu-config…), здесь они не запускаются. Для этого в описании цепочки
стоит `CMAKE_IGNORE_PATH`, а `build-engine.sh` снимает из кэша записи,
найденные раньше, и останавливается, если после настройки такие остались.

Перед общей сборкой порождаются все заголовки из `DerivedSources`: ninja
узнаёт зависимости по ним только после первой удачной сборки файла, и
иначе возникает гонка (так падал `WebKitDirectoryInputStreamData.h`).

### Первая проверка на стенде

```sh
./wpe.sh engine-check              # собрать tools/wpe-smoke.c против stage/
./wpe.sh engine-smoke              # загрузить https://example.com/ на стенде
./wpe.sh engine-smoke https://…    # или другую страницу
```

`wpe-smoke` создаёт WebView на безэкранной площадке WPE, загружает страницу
и через JavaScript читает её заголовок и длину текста. Это проверяет сразу
запуск процессов движка, их связь, сеть, разбор и выполнение страницы и EGL
в процессе страниц.

Всё кладётся во временный каталог на стенде и после проверки убирается
(`KEEP=1` — оставить для разбора). Одно место в `/system` нужно: путь к
процессам движка вшит при сборке (`/system/libexec/wpe-webkit-2.0`), а
выпускная сборка WebKit не слушает `WEBKIT_EXEC_PATH`. Там создаётся пустой
каталог, к нему на время проверки подключается временный (`mount --bind`).

Процесс страниц без EGL не запускается вовсе («Could not create EGL
display… Aborting»), поэтому проверка идёт с `NEED_OPENGL=1` — нужен этап 6.
