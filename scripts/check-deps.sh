#!/usr/bin/env bash
# Проверка зависимостей: собрать маленькие программы против stage/root и
# запустить их на стенде (./wpe.sh smoke). Запускается внутри контейнера:
#   ./wpe.sh deps-check
#
# По мере сборки групп сюда добавляются новые проверки.

set -euo pipefail
. "$REPO/scripts/env.sh"

OUT=$BUILD/deps-test
mkdir -p "$OUT"
export PKG_CONFIG_SYSROOT_DIR="$STAGE" PKG_CONFIG_LIBDIR="$SYSDIR/lib64/pkgconfig" PKG_CONFIG_PATH=

# --- glib, gobject, gio -------------------------------------------------------
if pkg-config --exists gio-2.0; then
    cat > "$OUT/hello-glib.c" <<'C'
#include <glib.h>
#include <gio/gio.h>
int main(void) {
    GHashTable *t = g_hash_table_new(g_str_hash, g_str_equal);
    g_hash_table_insert(t, "ключ", "значение");
    GRegex *re = g_regex_new("^зн", 0, 0, NULL);          /* pcre2 */
    gboolean m = g_regex_match(re, g_hash_table_lookup(t, "ключ"), 0, NULL);
    GFile *f = g_file_new_for_path("/system/lib64");      /* gio */
    GFileType ft = g_file_query_file_type(f, 0, NULL);
    GMainLoop *loop = g_main_loop_new(NULL, FALSE);       /* главный цикл */
    g_timeout_add(10, (GSourceFunc)g_main_loop_quit, loop);
    g_main_loop_run(loop);
    g_print("hello-glib: glib %u.%u.%u, regex %s, /system/lib64 %s, цикл отработал\n",
            glib_major_version, glib_minor_version, glib_micro_version,
            m ? "да" : "НЕТ", ft == G_FILE_TYPE_DIRECTORY ? "каталог" : "НЕ каталог");
    return 0;
}
C
    say "hello-glib"
    "$CLANG" $OH $CFLAGS_COMMON $(pkg-config --cflags gio-2.0) $OHLINK \
        -o "$OUT/hello-glib" "$OUT/hello-glib.c" $(pkg-config --libs gio-2.0)
    file -b "$OUT/hello-glib" | cut -d, -f1-2
    llvm-readelf-18 -d "$OUT/hello-glib" | awk '/NEEDED/ {gsub(/[][]/, "", $NF); print "    " $NF}'
fi

# --- graphics: xkbcommon, epoxy, png, jpeg, webp ------------------------------
if pkg-config --exists xkbcommon epoxy libpng16 libjpeg libwebp; then
    cat > "$OUT/hello-graphics.c" <<'C'
#include <stdio.h>
#include <png.h>
#include <jpeglib.h>
#include <webp/decode.h>
#include <xkbcommon/xkbcommon.h>
#include <epoxy/egl.h>
int main(void) {
    struct jpeg_error_mgr jerr;
    jpeg_std_error(&jerr);
    int w = WebPGetDecoderVersion();
    /* Без каталогов раскладок: на устройстве их нет, проверяем саму библиотеку. */
    struct xkb_context *ctx = xkb_context_new(XKB_CONTEXT_NO_DEFAULT_INCLUDES);
    /* epoxy: EGL ищется в libEGL.so.1 во время работы — проверяем, что нашёлся. */
    EGLDisplay d = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    EGLint major = 0, minor = 0;
    EGLBoolean ok = d != EGL_NO_DISPLAY && eglInitialize(d, &major, &minor);
    printf("hello-graphics: png %s, jpeg %d, webp %d.%d.%d, xkbcommon %s, EGL %s %d.%d\n",
           png_get_libpng_ver(NULL), JPEG_LIB_VERSION,
           (w >> 16) & 0xff, (w >> 8) & 0xff, w & 0xff,
           ctx ? "да" : "НЕТ", ok ? "да" : "НЕТ", major, minor);
    return 0;
}
C
    say "hello-graphics"
    "$CLANG" $OH $CFLAGS_COMMON $(pkg-config --cflags xkbcommon epoxy libpng16 libjpeg libwebp) $OHLINK \
        -o "$OUT/hello-graphics" "$OUT/hello-graphics.c" \
        $(pkg-config --libs --static libpng16 libjpeg libwebp) $(pkg-config --libs xkbcommon epoxy)
    file -b "$OUT/hello-graphics" | cut -d, -f1-2
    llvm-readelf-18 -d "$OUT/hello-graphics" | awk '/NEEDED/ {gsub(/[][]/, "", $NF); print "    " $NF}'
fi

say "готово: build/deps-test/. Запуск на стенде: ./wpe.sh smoke"
