#!/usr/bin/env bash
# Этап 4. Зависимости движка в stage/root/system.
# Запускается внутри контейнера:
#
#   ./wpe.sh deps              все группы по порядку
#   ./wpe.sh deps base         одна группа
#   ./wpe.sh deps glib         одна библиотека (и только она)
#
# Группы совпадают с sources.list. Порядок важен: каждая следующая
# опирается на предыдущие.

set -euo pipefail
. "$REPO/scripts/env.sh"
. "$REPO/scripts/build-lib.sh"

mkdir -p "$SYSDIR/lib64/pkgconfig" "$SYSDIR/include"

# ==============================================================================
#  base: описание zlib, libffi, pcre2, glib
# ==============================================================================

b_zlib_pc() {
    # zlib не собираем: libz.so и zlib.h есть в пакете разработчика. Но
    # описания для pkg-config там нет, а libpng, freetype, libsoup, WebKit
    # спрашивают именно его. Пишем своё. Путей в нём нет: заголовок и
    # библиотека лежат в sysroot, компилятор находит их сам.
    local ver
    ver=$(sed -n 's/^#define ZLIB_VERSION "\(.*\)"/\1/p' "$SYSROOT/usr/include/zlib.h")
    [ -n "$ver" ] || die "не найдена версия zlib в $SYSROOT/usr/include/zlib.h"
    cat > "$SYSDIR/lib64/pkgconfig/zlib.pc" <<EOF
# Порождено scripts/deps.sh: zlib из пакета разработчика OpenHarmony.
Name: zlib
Description: zlib из пакета разработчика OpenHarmony
Version: $ver
Libs: -lz
Cflags:
EOF
}

b_libffi() {
    autotools libffi --disable-shared --enable-static --disable-docs
}

b_pcre2() {
    autotools pcre2 --disable-shared --enable-static --enable-unicode \
        --disable-pcre2grep-libz --disable-pcre2grep-libbz2 --disable-pcre2test-libreadline
}

b_proxy_libintl() {
    # Заглушка libintl, которую glib берёт подпроектом при -Dnls=disabled
    # (в musl OpenHarmony своей нет). Отдельно не собирается — её кладём
    # в subprojects/ рабочей копии glib, см. b_glib.
    :
}

b_glib() {
    local src; src=$(lib_src glib)
    # Подпроект proxy-libintl: в выпуске glib лежит только .wrap со ссылкой
    # на git. Подкладываем свою копию из third_party, чтобы meson не ходил
    # в сеть. Рабочая копия glib — не в git, так что это её не портит.
    local pl; pl=$(lib_src proxy-libintl)
    rm -rf "$src/subprojects/proxy-libintl"
    cp -a "$pl" "$src/subprojects/proxy-libintl"
    rm -rf "$src/subprojects/proxy-libintl/.git"
    # Подложенное не должно считаться правкой рабочей копии (patches.sh status).
    grep -qx '/subprojects/proxy-libintl/' "$src/.git/info/exclude" \
        || echo '/subprojects/proxy-libintl/' >> "$src/.git/info/exclude"

    meson_build glib \
        -Dtests=false -Dnls=disabled -Dlibmount=disabled -Dselinux=disabled \
        -Dxattr=false -Dglib_assert=false -Dglib_checks=false \
        -Dman=false -Dgtk_doc=false

    # В описаниях pkg-config записаны пути к утилитам glib (glib-mkenums,
    # glib-genmarshal…). Это сборки под OpenHarmony, а запускаться должны
    # утилиты машины сборки. Оставляем одни имена — тогда они ищутся по PATH.
    # Абсолютный путь не годится: pkg-config припишет к нему stage/root.
    sed -i 's|\${bindir}/||g' \
        "$SYSDIR/lib64/pkgconfig/glib-2.0.pc" \
        "$SYSDIR/lib64/pkgconfig/gio-2.0.pc" \
        "$SYSDIR/lib64/pkgconfig/gobject-2.0.pc"
}

group_base() { b_zlib_pc; b_libffi; b_pcre2; b_glib; }

# ==============================================================================
#  graphics: libxkbcommon, libepoxy, libpng, libjpeg-turbo, libwebp
# ==============================================================================

b_libxkbcommon() {
    # Разбор раскладок клавиатуры для WPEPlatform. X11, Wayland, реестр
    # раскладок и утилиты не нужны.
    meson_build libxkbcommon \
        -Denable-x11=false -Denable-wayland=false -Denable-xkbregistry=false \
        -Denable-docs=false -Denable-tools=false
}

b_libepoxy() {
    # Позднее связывание с EGL/GLES: функции ищутся в libEGL.so.1 и
    # libGLESv2.so.2 во время работы. GLX и X11 не нужны.
    meson_build libepoxy -Dglx=no -Dx11=false -Degl=yes -Dtests=false
}

b_libpng() {
    # zlib не собираем: libz.so есть в пакете разработчика (на стенде —
    # libshared_libz.z.so, см. заметки этапа 4 в README).
    autotools libpng --disable-shared --enable-static
}

b_libjpeg_turbo() {
    cmake_build libjpeg-turbo -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF
}

b_libwebp() {
    autotools libwebp --disable-shared --enable-static \
        --enable-libwebpdemux --enable-libwebpmux \
        --disable-gl --disable-sdl --disable-png --disable-jpeg --disable-tiff --disable-gif
}

group_graphics() { b_libxkbcommon; b_libepoxy; b_libpng; b_libjpeg_turbo; b_libwebp; }

# ==============================================================================
#  fonts: icu, freetype, harfbuzz, expat, fontconfig
# ==============================================================================

b_icu() {
    # Свой ICU, а не /system/lib64/libicu.so: переходник OpenHarmony выставляет
    # наружу лишь часть ICU (нет языковых соглашений, приведения регистра с
    # учётом языка, поиска по тексту), а WebKit всё это использует.
    # Версия 74.2 — та же, что в дереве OpenHarmony.
    #
    # ICU собирается в два захода: сперва её средства для машины сборки
    # (порождают данные), потом сама библиотека под цель с --with-cross-build.
    local src; src=$(lib_src icu)

    if lib_begin_as icu-host icu host; then
        (
            # Обычный компилятор машины сборки, без наших доводов.
            unset CC CXX AR RANLIB STRIP NM CFLAGS CXXFLAGS LDFLAGS \
                  PKG_CONFIG_LIBDIR PKG_CONFIG_PATH PKG_CONFIG_SYSROOT_DIR
            cd "$BLD/icu-host"
            run_logged icu-host "$src/source/configure" \
                --disable-shared --enable-static --disable-tests --disable-samples \
                --disable-extras --disable-layoutex
            run_logged icu-host make -j"$JOBS"
        )
        lib_end icu-host
    fi

    if lib_begin_as icu icu target "$(cat "$STAMPS/icu-host")"; then
        (
            . "$TC/autotools.env"
            cd "$BLD/icu"
            run_logged icu "$src/source/configure" \
                --host=x86_64-unknown-linux-musl --prefix="$ROOT" --libdir="$ROOT/lib64" \
                --with-cross-build="$BLD/icu-host" \
                --enable-shared --disable-static \
                --disable-tests --disable-samples --disable-extras --disable-layoutex \
                --disable-tools
            run_logged icu make -j"$JOBS"
            run_logged icu make install DESTDIR="$STAGE"
        )
        lib_end icu
    fi
}

b_freetype() {
    # Без harfbuzz: иначе зависимость кольцевая (harfbuzz собирается следом
    # и видит freetype).
    meson_build freetype -Dharfbuzz=disabled -Dbrotli=disabled -Dpng=enabled -Dzlib=system
}

b_harfbuzz() {
    meson_build harfbuzz \
        -Dglib=enabled -Dicu=enabled -Dfreetype=enabled \
        -Dcairo=disabled -Dtests=disabled -Ddocs=disabled -Dintrospection=disabled
}

b_expat() {
    autotools expat --disable-shared --enable-static \
        --without-examples --without-tests --without-docbook
}

b_fontconfig() {
    # Нужен не самому WPE, а Skia: она ищет шрифты через fontconfig.
    meson_build fontconfig \
        --sysconfdir /system/etc \
        -Ddoc=disabled -Dtests=disabled -Dtools=disabled -Dnls=disabled \
        -Dcache-build=disabled \
        -Dbaseconfig-dir=/system/etc/fonts \
        -Dtemplate-dir=/system/etc/fonts/conf.avail \
        -Dxml-dir=/system/etc/fonts \
        -Ddefault-fonts-dirs=/system/fonts \
        -Dadditional-fonts-dirs=no
    # Шрифты устройства — в /system/fonts. Без этого fontconfig ищет их в
    # /usr/share/fonts, которого на устройстве нет, и часть надписей
    # (кнопки, поля) не рисуется. Прежняя сборка правила fonts.conf при
    # укладке, теперь каталог задан при сборке.
}

group_fonts() { b_icu; b_freetype; b_harfbuzz; b_expat; b_fontconfig; }

# ==============================================================================
#  data: libxml2, sqlite
# ==============================================================================

b_libxml2() {
    autotools libxml2 --disable-shared --enable-static \
        --without-python --without-lzma --without-iconv --without-debug
}

b_sqlite() {
    autotools sqlite --disable-shared --enable-static --disable-readline
}

group_data() { b_libxml2; b_sqlite; }

# ==============================================================================
#  net: libtasn1, libgpg-error, libgcrypt, openssl, nghttp2, libpsl, libsoup,
#       glib-networking
# ==============================================================================
# Сетевая часть WPE прибита к libsoup, выбора с curl нет. libsoup тянет
# nghttp2 (HTTP/2) и libpsl (доменные суффиксы), защищённые соединения ей
# даёт glib-networking поверх OpenSSL.
#
# gl_cv_have_weak=no (libgpg-error, libgcrypt): OpenHarmony выбросил из своей
# musl pthread_cancel, а gnulib проверяет «потоки подключены» именно по нему.

b_libtasn1() {
    autotools libtasn1 --disable-shared --enable-static --disable-doc --disable-gtk-doc
}

b_libgpg_error() {
    autotools libgpg-error --disable-shared --enable-static \
        --disable-nls --disable-doc --disable-tests --enable-threads=posix \
        gl_cv_have_weak=no
}

b_libgcrypt() {
    # libgcrypt спрашивает о libgpg-error сценарий gpg-error-config.
    # Настоящий назвал бы пути на устройстве (/system/...), которых на машине
    # сборки нет, — подкладываем свой, с путями промежуточного корня.
    local ver; ver=$(awk '{print $2}' "$REPO/third_party/libgpg-error/.oneir-source")
    mkdir -p "$SYSDIR/bin"
    cat > "$SYSDIR/bin/gpg-error-config" <<EOF
#!/bin/sh
# Порождено scripts/deps.sh: сведения о libgpg-error для сборки libgcrypt.
while [ \$# -gt 0 ]; do
    case "\$1" in
        --version) echo "$ver" ;;
        --cflags)  echo "-I$SYSDIR/include" ;;
        --libs)    echo "-L$SYSDIR/lib64 -lgpg-error" ;;
    esac
    shift
done
EOF
    chmod +x "$SYSDIR/bin/gpg-error-config"
    autotools libgcrypt --disable-shared --enable-static \
        --disable-doc --disable-tests --with-libgpg-error-prefix="$SYSDIR" \
        gl_cv_have_weak=no
}

b_openssl() {
    # Своё средство настройки. --openssldir — где искать доверенные
    # удостоверения уже на устройстве: /system/etc/ssl/cert.pem и certs/.
    local src; src=$(lib_src openssl)
    lib_begin openssl Configure linux-x86_64 no-shared no-tests no-asm "LDFLAGS=$OHLINK" || return 0
    (
        cd "$BLD/openssl"
        run_logged openssl "$src/Configure" linux-x86_64 \
            --prefix="$ROOT" --libdir=lib64 --openssldir=/system/etc/ssl \
            no-shared no-tests no-asm \
            CC="$CLANG" CFLAGS="$OH $CFLAGS_COMMON" LDFLAGS="$OHLINK" \
            AR=llvm-ar-18 RANLIB=llvm-ranlib-18
        # LDFLAGS обязательно: модуль legacy.so связывается как разделяемая
        # библиотека, и без --unwindlib=none clang ищет libunwind.a.
        run_logged openssl make -j"$JOBS"
        run_logged openssl make install_sw DESTDIR="$STAGE"
    )
    lib_end openssl
}

b_nghttp2() {
    autotools nghttp2 --enable-lib-only --disable-shared --enable-static
}

b_libpsl() {
    # builtin=true — таблица доменных окончаний встроена в библиотеку (она
    # лежит в выпуске). Без неё libsoup жалуется на каждый запрос, а печенья
    # по доменам разбираются неверно. runtime=no — без libidn2.
    meson_build libpsl -Druntime=no -Dbuiltin=true -Dtests=false
}

b_libsoup() {
    # tls_check=false: проверка готовой glib-networking, а мы собираем её
    # следом — настройка расплетает этот порядок.
    meson_build libsoup \
        -Dgssapi=disabled -Dntlm=disabled -Dbrotli=disabled -Dsysprof=disabled \
        -Dintrospection=disabled -Dvapi=disabled -Ddocs=disabled \
        -Dtests=false -Dtls_check=false
}

b_glib_networking() {
    # Установка спотыкается на gio-querymodules: он собран под OpenHarmony и
    # здесь не запускается. Он лишь готовит список дополнений gio, без списка
    # gio просматривает каталог сам. Поэтому ошибку установки глотаем и
    # проверяем по файлу.
    local src; src=$(lib_src glib-networking)
    local args=(-Dgnutls=disabled -Dopenssl=enabled -Dlibproxy=disabled
                -Dgnome_proxy=disabled -Dinstalled_tests=false)
    lib_begin glib-networking meson "$(meson --version)" "${args[@]}" || return 0
    run_logged glib-networking meson setup "$BLD/glib-networking" "$src" \
        --cross-file "$TC/ohos.cross" --buildtype release --wrap-mode=nodownload "${args[@]}"
    run_logged glib-networking ninja -C "$BLD/glib-networking" -j"$JOBS"
    DESTDIR="$STAGE" ninja -C "$BLD/glib-networking" install >> "$LOGS/glib-networking.log" 2>&1 || true
    [ -f "$SYSDIR/lib64/gio/modules/libgioopenssl.so" ] \
        || die "glib-networking не поставила libgioopenssl.so, журнал: build/logs/glib-networking.log"
    lib_end glib-networking
}

group_net() {
    b_libtasn1; b_libgpg_error; b_libgcrypt; b_openssl
    b_nghttp2; b_libpsl; b_libsoup; b_glib_networking
}

# ==============================================================================
#  Разбор доводов
# ==============================================================================

DEP_GROUPS="base graphics fonts data net"

run_target() {
    local t=$1
    if [[ " $DEP_GROUPS " == *" $t "* ]]; then
        say "группа $t"; "group_$t"
    elif declare -F "b_${t//-/_}" >/dev/null; then
        "b_${t//-/_}"
    else
        die "нет группы или библиотеки «$t» (группы: $DEP_GROUPS)"
    fi
}

if [ $# -eq 0 ]; then set -- $DEP_GROUPS; fi
for t in "$@"; do run_target "$t"; done

say "готово: stage/root/system"
