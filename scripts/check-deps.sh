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
#include <locale.h>
#include <glib.h>
#include <gio/gio.h>
int main(void) {
    /* Без setlocale musl отвечает glib «кодировка ASCII», и g_print заменяет
       кириллицу звёздочками, какой бы LANG ни стоял. */
    setlocale(LC_ALL, "");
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

# --- fonts: icu, freetype, harfbuzz, fontconfig --------------------------------
if pkg-config --exists icu-uc icu-i18n freetype2 harfbuzz harfbuzz-icu fontconfig; then
    cat > "$OUT/hello-fonts.c" <<'C'
#include <stdio.h>
#include <string.h>
#include <unicode/ucol.h>
#include <unicode/uloc.h>
#include <unicode/ustring.h>
#include <unicode/uversion.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include <hb.h>
#include <hb-ft.h>
#include <fontconfig/fontconfig.h>
int main(void) {
    /* ICU: сравнение строк по правилам русского языка — то, чего нет в
       переходнике libicu.so OpenHarmony. Нужны данные ICU (libicudata). */
    UErrorCode e = U_ZERO_ERROR;
    UCollator *c = ucol_open("ru", &e);
    UChar a[8], b[8];
    u_uastrcpy(a, "e"); u_uastrcpy(b, "z");
    int cmp = U_SUCCESS(e) ? ucol_strcoll(c, a, -1, b, -1) : 9;
    UVersionInfo v; char vs[U_MAX_VERSION_STRING_LENGTH]; u_getVersion(v); u_versionToString(v, vs);

    /* freetype + harfbuzz: открыть системный шрифт и разметить строку. */
    FcInit();
    FcPattern *p = FcNameParse((const FcChar8 *)"sans-serif");
    FcConfigSubstitute(NULL, p, FcMatchPattern); FcDefaultSubstitute(p);
    FcResult r; FcPattern *m = FcFontMatch(NULL, p, &r);
    FcChar8 *file = NULL;
    if (m) FcPatternGetString(m, FC_FILE, 0, &file);
    int nfonts = 0;
    FcFontSet *fs = FcConfigGetFonts(NULL, FcSetSystem);
    if (fs) nfonts = fs->nfont;

    FT_Library ft; FT_Face face = NULL; int glyphs = -1;
    FT_Init_FreeType(&ft);
    if (file && FT_New_Face(ft, (const char *)file, 0, &face) == 0) {
        FT_Set_Char_Size(face, 0, 16 * 64, 96, 96);
        hb_font_t *f = hb_ft_font_create_referenced(face);
        hb_buffer_t *buf = hb_buffer_create();
        hb_buffer_add_utf8(buf, "Привет", -1, 0, -1);
        hb_buffer_guess_segment_properties(buf);
        hb_shape(f, buf, NULL, 0);
        glyphs = (int)hb_buffer_get_length(buf);
    }
    int ftmaj, ftmin, ftpat; FT_Library_Version(ft, &ftmaj, &ftmin, &ftpat);
    printf("hello-fonts: icu %s, ru e<z %s, freetype %d.%d.%d, harfbuzz %s, "
           "fontconfig шрифтов %d, sans-serif → %s, глифов в «Привет» %d\n",
           vs, cmp < 0 ? "да" : "НЕТ", ftmaj, ftmin, ftpat, hb_version_string(),
           nfonts, file ? (const char *)file : "(нет)", glyphs);
    return 0;
}
C
    say "hello-fonts"
    "$CLANG" $OH $CFLAGS_COMMON $(pkg-config --cflags icu-uc icu-i18n freetype2 harfbuzz fontconfig) $OHLINK \
        -o "$OUT/hello-fonts" "$OUT/hello-fonts.c" \
        $(pkg-config --libs icu-uc icu-i18n freetype2 harfbuzz fontconfig)
    file -b "$OUT/hello-fonts" | cut -d, -f1-2
    llvm-readelf-18 -d "$OUT/hello-fonts" | awk '/NEEDED/ {gsub(/[][]/, "", $NF); print "    " $NF}'
fi

# --- data + net: libxml2, sqlite, gcrypt, openssl, libsoup, glib-networking -----
if pkg-config --exists libsoup-3.0 libxml-2.0 sqlite3 libgcrypt openssl; then
    cat > "$OUT/hello-net.c" <<'C'
#include <locale.h>
#include <stdio.h>
#include <string.h>
#include <libxml/parser.h>
#include <sqlite3.h>
#include <gcrypt.h>
#include <openssl/opensslv.h>
#include <libsoup/soup.h>
int main(int argc, char **argv) {
    setlocale(LC_ALL, "");
    const char *url = argc > 1 ? argv[1] : "https://example.com/";

    /* libxml2: разобрать строку. */
    const char *xml = "<a><b>привет</b></a>";
    xmlDocPtr doc = xmlReadMemory(xml, (int)strlen(xml), "x.xml", "UTF-8", 0);
    /* sqlite: база в памяти. */
    sqlite3 *db; char *err = NULL;
    int sq = sqlite3_open(":memory:", &db) == SQLITE_OK &&
             sqlite3_exec(db, "create table t(x); insert into t values(1);", NULL, NULL, &err) == SQLITE_OK;
    /* gcrypt: версия и самопроверка. */
    const char *gc = gcry_check_version(NULL);

    /* glib-networking: есть ли защищённые соединения (дополнение gio). */
    GTlsBackend *tls = g_tls_backend_get_default();
    gboolean has_tls = g_tls_backend_supports_tls(tls);

    /* libsoup: настоящий запрос по HTTPS. */
    SoupSession *s = soup_session_new_with_options("timeout", 15, NULL);
    SoupMessage *m = soup_message_new("GET", url);
    GError *e = NULL;
    GBytes *body = soup_session_send_and_read(s, m, NULL, &e);
    char res[256];
    if (body)
        snprintf(res, sizeof res, "%s → %u, %zu байт", url,
                 soup_message_get_status(m), g_bytes_get_size(body));
    else
        snprintf(res, sizeof res, "%s → ошибка: %s", url, e ? e->message : "?");

    printf("hello-net: libxml2 %s, sqlite %s %s, gcrypt %s, %s, libsoup %u.%u.%u, TLS %s (%s)\n",
           doc ? "да" : "НЕТ", sqlite3_libversion(), sq ? "да" : "НЕТ", gc ? gc : "НЕТ",
           OPENSSL_VERSION_TEXT, soup_get_major_version(), soup_get_minor_version(),
           soup_get_micro_version(), has_tls ? "да" : "НЕТ", G_OBJECT_TYPE_NAME(tls));
    printf("hello-net: %s\n", res);
    return 0;
}
C
    say "hello-net"
    "$CLANG" $OH $CFLAGS_COMMON $(pkg-config --cflags libsoup-3.0 libxml-2.0 sqlite3 libgcrypt openssl) $OHLINK \
        -o "$OUT/hello-net" "$OUT/hello-net.c" \
        $(pkg-config --libs libsoup-3.0) $(pkg-config --libs --static libxml-2.0 sqlite3 libgcrypt)
    file -b "$OUT/hello-net" | cut -d, -f1-2
    llvm-readelf-18 -d "$OUT/hello-net" | awk '/NEEDED/ {gsub(/[][]/, "", $NF); print "    " $NF}'
fi

say "готово: build/deps-test/. Запуск на стенде: ./wpe.sh smoke"
