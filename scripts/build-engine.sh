#!/usr/bin/env bash
# Этап 5. WPE WebKit. Запускается внутри контейнера: ./wpe.sh engine
#
# Собирается из рабочей копии build/src/wpewebkit (выпуск + patches/wpewebkit)
# в build/obj/wpewebkit, ставится в stage/root/system.
#
# Сборка долгая (около восьми тысяч единиц перевода), поэтому каталог сборки
# не стирается: повторный запуск продолжает с места остановки. Настройка
# (cmake) запускается заново, только если изменились патчи или переключатели.
# Начать с чистого листа: FRESH=1 ./wpe.sh engine
# Только проверить настройку (минуты, а не часы): CONFIGURE_ONLY=1 ./wpe.sh engine

set -euo pipefail
. "$REPO/scripts/env.sh"
. "$REPO/scripts/build-lib.sh"

[ -f "$SYSDIR/lib64/pkgconfig/libsoup-3.0.pc" ] || die "нет зависимостей — сначала ./wpe.sh deps"

NAME=wpewebkit
B=$BLD/$NAME
LOG=$LOGS/$NAME.log

# Поиск описаний — только в промежуточном корне, иначе CMake подхватит
# описания машины сборки (её glib) с чужими версиями и путями.
export PKG_CONFIG_SYSROOT_DIR="$STAGE"
export PKG_CONFIG_LIBDIR="$SYSDIR/lib64/pkgconfig"
export PKG_CONFIG_PATH="$SYSDIR/lib64/pkgconfig"

# ==============================================================================
#  Переключатели
# ==============================================================================
# Замысел: движок, который показывает страницы, и ничего сверх того.
# Звук и видео (GStreamer) пока выключены — их добавит группа media.

OPTS=(
    -DPORT=WPE
    # Программы из stage — под OpenHarmony; см. scripts/toolchain.sh.
    # Повторено здесь, чтобы смена вошла в отпечаток и настройка повторилась.
    "-DCMAKE_IGNORE_PATH=$SYSDIR/bin;$SYSDIR/sbin"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$ROOT"
    -DCMAKE_INSTALL_LIBDIR=lib64

    # Хвост каждой строки связывания C++: наша libc++, а также libsharpyuv
    # (часть libwebp, вынесенная с 1.3, но не упомянутая в её описании) и
    # libintl (заглушка, которую glib собирает при -Dnls=disabled). Через
    # обычные доводы связывания не задать — WebKit их перетирает.
    "-DCMAKE_CXX_STANDARD_LIBRARIES=-L$CXX18/lib $CXXLIBS -L$SYSDIR/lib64 -lsharpyuv -lintl"

    # --- Площадки вывода -----------------------------------------------------
    # WPEPlatform — под него пишется наша площадка поверх поверхности
    # OpenHarmony (этап 7). Безэкранная — для проверок без окна.
    -DENABLE_WPE_PLATFORM=ON
    -DENABLE_WPE_PLATFORM_HEADLESS=ON
    -DENABLE_WPE_PLATFORM_DRM=OFF
    -DENABLE_WPE_PLATFORM_WAYLAND=OFF
    -DENABLE_WPE_LEGACY_API=OFF
    -DENABLE_WPE_QT_API=OFF

    # --- Звук и видео — пока выключены ---------------------------------------
    # patches/wpewebkit/0001 нужен именно для этого сочетания.
    -DENABLE_VIDEO=OFF
    -DUSE_GSTREAMER=OFF
    -DENABLE_MEDIA_SOURCE=OFF
    -DENABLE_WEB_AUDIO=OFF
    -DENABLE_MEDIA_STREAM=OFF
    -DENABLE_WEB_RTC=OFF
    -DENABLE_WEB_CODECS=OFF

    # --- Изображения сверх обычных -------------------------------------------
    -DUSE_JPEGXL=OFF
    -DUSE_AVIF=OFF
    -DUSE_LCMS=OFF

    # --- Текстовое -----------------------------------------------------------
    -DENABLE_XSLT=OFF
    -DUSE_WOFF2=OFF
    -DUSE_LIBHYPHEN=OFF

    # --- Правописание, речь, доступность -------------------------------------
    -DENABLE_SPELLCHECK=OFF
    -DENABLE_SPEECH_SYNTHESIS=OFF
    -DUSE_FLITE=OFF
    -DUSE_ATK=OFF

    # --- Прямой доступ к видеоустройству -------------------------------------
    # Вывод через поверхность OpenHarmony, не через DRM.
    -DUSE_LIBDRM=OFF
    -DUSE_GBM=OFF

    # --- Прочее --------------------------------------------------------------
    -DENABLE_BUBBLEWRAP_SANDBOX=OFF
    -DENABLE_GAMEPAD=OFF
    -DENABLE_WEBDRIVER=OFF
    -DENABLE_MINIBROWSER=OFF
    -DENABLE_INTROSPECTION=OFF
    -DENABLE_DOCUMENTATION=OFF
    -DENABLE_JOURNALD_LOG=OFF
    -DUSE_LIBBACKTRACE=OFF
    -DUSE_SYSPROF_CAPTURE=OFF
    -DDEVELOPER_MODE=OFF
)

# ==============================================================================
#  Исходники и настройка
# ==============================================================================

SRC=$(lib_src "$NAME")
mkdir -p "$LOGS"

if [ "${FRESH:-0}" = 1 ]; then
    say "FRESH=1: каталог сборки стирается"
    rm -rf "$B" "$STAMPS/$NAME-configure" "$STAMPS/$NAME"
fi

FP=$(lib_fingerprint "$NAME" cmake "$(cmake --version | head -1)" "${OPTS[@]}")
if [ -f "$B/CMakeCache.txt" ] && [ "$(cat "$STAMPS/$NAME-configure" 2>/dev/null)" = "$FP" ]; then
    printf '\033[2m    настройка не менялась\033[0m\n'
else
    say "настройка WPE WebKit $(awk '{print $2}' "$REPO/third_party/$NAME/.oneir-source")"
    rm -f "$STAMPS/$NAME"
    mkdir -p "$B"
    # Найденное раньше в stage/root/system/bin остаётся в кэше и при новой
    # настройке не ищется заново — снимаем эти записи (cmake -U).
    unset_args=()
    if [ -f "$B/CMakeCache.txt" ]; then
        while IFS= read -r v; do unset_args+=(-U "$v"); done \
            < <(grep "=$SYSDIR/s\{0,1\}bin/" "$B/CMakeCache.txt" | cut -d: -f1)
    fi
    echo "+ cmake ${OPTS[*]}" > "$LOG"
    run_logged "$NAME" cmake -S "$SRC" -B "$B" -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$TC/ohos.toolchain.cmake" ${unset_args[@]+"${unset_args[@]}"} "${OPTS[@]}"
    if grep -n "=$SYSDIR/s\{0,1\}bin/" "$B/CMakeCache.txt"; then
        die "настройка взяла программы из stage/root/system/bin (они под OpenHarmony и здесь не запускаются)"
    fi
    mkdir -p "$STAMPS"; echo "$FP" > "$STAMPS/$NAME-configure"
fi

if [ "${CONFIGURE_ONLY:-0}" = 1 ]; then
    say "CONFIGURE_ONLY=1: только настройка, сборка пропущена"
    exit 0
fi

if [ -f "$STAMPS/$NAME" ] && [ "${FORCE:-0}" != 1 ]; then
    warn "движок уже собран и поставлен (FORCE=1 — довести сборку и поставить заново)"
    exit 0
fi

# ==============================================================================
#  Порождаемые заголовки — до общей сборки
# ==============================================================================
# Часть заголовков создаётся по ходу сборки отдельными командами, а ninja
# узнаёт зависимости по заголовкам только после первой удачной сборки файла.
# Отсюда гонка: так падал WebKitDirectoryInputStreamData.h, и повтор не
# помогал — порядок каждый раз случайный. Порождаем всё такое заранее.

say "порождаемые заголовки"
mapfile -t gen < <(
    ninja -C "$B" -t targets all \
        | awk -F': ' '$2 == "CUSTOM_COMMAND" { print $1 }' \
        | grep -E '^DerivedSources/.*\.h$' || true
)
if [ "${#gen[@]}" -gt 0 ]; then
    echo "    штук: ${#gen[@]}"
    ninja -C "$B" -j"$JOBS" "${gen[@]}" >> "$LOG" 2>&1 \
        || { tail -40 "$LOG"; die "не удалось породить заголовки, журнал: build/logs/$NAME.log"; }
fi

# ==============================================================================
#  Сборка
# ==============================================================================
# Повтор — на случай похожей гонки, которой мы ещё не встречали: он дёшев.

say "сборка (журнал: build/logs/$NAME.log)"
# Успех — по коду возврата ninja. Пробный прогон (ninja -n) для этого не
# годится: в WebKit есть служебные цели, которые устаревают при каждом
# запуске, и «работа» находится всегда.
ok=0
for attempt in 1 2; do
    set +e
    ninja -C "$B" -j"$JOBS" 2>&1 | tee -a "$LOG" \
        | grep -E --line-buffered '^\[[0-9]+/[0-9]+\]|FAILED' \
        | awk '/FAILED/ { print "    " $0; next }
               { split($1, a, /[\[\/\]]/); if (a[2] % 250 == 0 || a[2] == a[3]) print "    " $1 }'
    rc=${PIPESTATUS[0]}
    set -e
    if [ "$rc" = 0 ]; then ok=1; break; fi
    [ "$attempt" = 1 ] && say "повтор после сбоя"
done
[ "$ok" = 1 ] || die "сборка не прошла, ошибки: grep -n -E 'FAILED|error:' -A6 build/logs/$NAME.log | tail -60"

say "установка в stage/root"
DESTDIR="$STAGE" run_logged "$NAME" ninja -C "$B" install
mkdir -p "$STAMPS"; echo "$FP" > "$STAMPS/$NAME"

say "готово"
ls -1 "$SYSDIR/lib64" | grep -i wpe | sed 's/^/    /'
ls -1 "$SYSDIR/libexec/wpe-webkit-2.0" 2>/dev/null | sed 's/^/    /' || true
