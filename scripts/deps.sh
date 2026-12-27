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
#  base: libffi, pcre2, glib
# ==============================================================================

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

group_base() { b_libffi; b_pcre2; b_glib; }

# ==============================================================================
#  Разбор доводов
# ==============================================================================

DEP_GROUPS="base"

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
