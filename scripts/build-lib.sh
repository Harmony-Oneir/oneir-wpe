# Помощники сборки одной библиотеки. Подключается после env.sh:
#   . "$REPO/scripts/env.sh"; . "$REPO/scripts/build-lib.sh"
#
# Каждая библиотека собирается из рабочей копии build/src/<имя> (выпуск +
# патчи) в каталоге build/obj/<имя> и ставится в stage/root (DESTDIR) так,
# будто живёт в /system.
#
# Метка build/stamps/<имя> хранит отпечаток рабочей копии и доводов сборки:
# если изменились патчи или доводы, библиотека пересобирается сама.
# Пересобрать вручную: FORCE=1, или удалить метку.

[ -f "$TC/ohos.cross" ] || die "нет описаний цепочки — сначала ./wpe.sh toolchain"
[ -f "$CXX18/lib/libc++.so" ] || die "нет libc++ 18 — сначала ./wpe.sh libcxx"

# lib_src ИМЯ — подготовить рабочую копию и напечатать её путь.
lib_src() {
    bash "$REPO/scripts/patches.sh" prepare "$1" >&2 || die "не удалось подготовить рабочую копию $1"
    echo "$WS/$1"
}

# Отпечаток: состояние рабочей копии ИСХОДНИКА + способ сборки + доводы.
lib_fingerprint() {
    local src=$1; shift
    { git -C "$WS/$src" -c safe.directory='*' rev-parse HEAD; printf '%s\n' "$@"; } | sha256sum | awk '{print $1}'
}

# lib_begin_as МЕТКА ИСХОДНИК доводы… — то же, что lib_begin, когда из одних
# исходников собирается несколько вещей (ICU для машины сборки и для цели).
lib_begin_as() {
    local name=$1 src=$2; shift 2
    local fp; fp=$(lib_fingerprint "$src" "$@")
    if [ "${FORCE:-0}" != 1 ] && [ -f "$STAMPS/$name" ] && [ "$(cat "$STAMPS/$name")" = "$fp" ]; then
        printf '\033[2m    %s — уже собрана\033[0m\n' "$name"
        return 1
    fi
    say "$name $(awk '{print $2}' "$REPO/third_party/$src/.oneir-source" 2>/dev/null)"
    rm -rf "$BLD/$name"; mkdir -p "$BLD/$name" "$LOGS"; : > "$LOGS/$name.log"
    LIB_FP=$fp
}

# lib_begin ИМЯ доводы… — вернуть 1, если уже собрано с теми же доводами.
lib_begin() { lib_begin_as "$1" "$1" "${@:2}"; }

lib_end() {
    mkdir -p "$STAMPS"; echo "$LIB_FP" > "$STAMPS/$1"
}

# autotools ИМЯ доводы-configure…
autotools() {
    local name=$1; shift
    local src; src=$(lib_src "$name")
    lib_begin "$name" autotools "$@" || return 0
    (
        . "$TC/autotools.env"
        cd "$BLD/$name"
        # --host с musl, а не ohos: config.sub в выпусках цель ohos не знает.
        run_logged "$name" "$src/configure" \
            --host=x86_64-unknown-linux-musl --prefix="$ROOT" --libdir="$ROOT/lib64" "$@"
        run_logged "$name" make -j"$JOBS"
        run_logged "$name" make install DESTDIR="$STAGE"
    )
    lib_end "$name"
}

# meson_build ИМЯ доводы-meson…
meson_build() {
    local name=$1; shift
    local src; src=$(lib_src "$name")
    lib_begin "$name" meson "$(meson --version)" "$@" || return 0
    # --wrap-mode=nodownload: ничего не качать во время сборки. Всё, что
    # нужно, лежит в third_party; недостающее подпроект — ошибка, а не
    # тихая загрузка из сети.
    run_logged "$name" meson setup "$BLD/$name" "$src" \
        --cross-file "$TC/ohos.cross" --buildtype release --wrap-mode=nodownload "$@"
    run_logged "$name" ninja -C "$BLD/$name" -j"$JOBS"
    DESTDIR="$STAGE" run_logged "$name" ninja -C "$BLD/$name" install
    lib_end "$name"
}

# cmake_build ИМЯ доводы-cmake…
cmake_build() {
    local name=$1; shift
    local src; src=$(lib_src "$name")
    lib_begin "$name" cmake "$@" || return 0
    run_logged "$name" cmake -S "$src" -B "$BLD/$name" -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$TC/ohos.toolchain.cmake" \
        -DCMAKE_INSTALL_PREFIX="$ROOT" -DCMAKE_INSTALL_LIBDIR=lib64 \
        -DCMAKE_BUILD_TYPE=Release "$@"
    run_logged "$name" ninja -C "$BLD/$name" -j"$JOBS"
    DESTDIR="$STAGE" run_logged "$name" ninja -C "$BLD/$name" install
    lib_end "$name"
}
