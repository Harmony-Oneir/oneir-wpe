#!/usr/bin/env bash
# Этап 3а. Описания перекрёстной сборки в build/toolchain/.
# Запускается внутри контейнера: ./wpe.sh toolchain
#
# Порождает (каждый раз заново, это быстро):
#   clang-rt/                      каталог времени исполнения для clang 18
#   crt/                           пустые crtbegin*.o / crtend*.o
#   ohos-bootstrap.toolchain.cmake для libc++ (без нашей libc++ и stage)
#   ohos.toolchain.cmake           для всего остального на CMake
#   ohos.cross                     для Meson
#   autotools.env                  переменные для сборок на configure

set -euo pipefail
. "$REPO/scripts/env.sh"

[ -d "$SYSROOT/usr/include" ] || die "нет sysroot: $SYSROOT"
mkdir -p "$TC" "$BDIR" "$RTDIR/lib/$TARGET" "$SYSDIR/lib64/pkgconfig" "$SYSDIR/include"

# --- Каталог времени исполнения -----------------------------------------------
builtins=$(ls "$NDK"/llvm/lib/clang/*/lib/$TARGET/libclang_rt.builtins.a 2>/dev/null | head -1)
[ -n "$builtins" ] || die "в пакете разработчика нет libclang_rt.builtins.a для $TARGET"
ln -sfn /usr/lib/llvm-18/lib/clang/18/include "$RTDIR/include"
cp -f "$builtins" "$RTDIR/lib/$TARGET/"

# --- Опорные объектные файлы --------------------------------------------------
: > "$TC/empty.c"
for f in crtbeginS.o crtendS.o crtbegin.o crtend.o; do
    "$CLANG" --target=$TARGET -c "$TC/empty.c" -o "$BDIR/$f"
done

# --- CMake: для libc++ --------------------------------------------------------
cat > "$TC/ohos-bootstrap.toolchain.cmake" <<EOF
# Порождено scripts/toolchain.sh — не править.
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_LIBRARY_ARCHITECTURE $TARGET)
set(CMAKE_C_COMPILER   $CLANG)
set(CMAKE_CXX_COMPILER $CLANGXX)
set(CMAKE_ASM_COMPILER $CLANG)
set(CMAKE_AR     /usr/bin/llvm-ar-18     CACHE FILEPATH "")
set(CMAKE_RANLIB /usr/bin/llvm-ranlib-18 CACHE FILEPATH "")
set(CMAKE_NM     /usr/bin/llvm-nm-18     CACHE FILEPATH "")
set(CMAKE_STRIP  /usr/bin/llvm-strip-18  CACHE FILEPATH "")
set(CMAKE_C_FLAGS_INIT   "$OH")
set(CMAKE_CXX_FLAGS_INIT "$OH")
set(CMAKE_ASM_FLAGS_INIT "$OH")
# -nostdlib++: clang++ для этой цели сам дописывает -lc++, а её ещё нет —
# libc++ собирается как раз этим описанием. Без ключа падает уже проверка
# компилятора в CMake.
set(CMAKE_EXE_LINKER_FLAGS_INIT    "$OHLINK -nostdlib++")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "$OHLINK -nostdlib++")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "$OHLINK -nostdlib++")
set(CMAKE_FIND_ROOT_PATH $SYSDIR $SYSROOT)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)
EOF

# --- CMake: для остального ----------------------------------------------------
cat > "$TC/ohos.toolchain.cmake" <<EOF
# Порождено scripts/toolchain.sh — не править.
include($TC/ohos-bootstrap.toolchain.cmake)
set(CMAKE_C_FLAGS_INIT   "$OH $CFLAGS_COMMON")
set(CMAKE_CXX_FLAGS_INIT "$OH $CFLAGS_COMMON $CXXSTD")
set(CMAKE_EXE_LINKER_FLAGS_INIT    "$OHLINK $CXXLINK")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "$OHLINK $CXXLINK")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "$OHLINK $CXXLINK")
set(CMAKE_PREFIX_PATH $SYSDIR)
# Программы из stage — сборки под OpenHarmony, здесь они не запускаются.
# Без этого find_program берёт их раньше /usr/bin: CMAKE_PREFIX_PATH ищется
# первым, а FIND_ROOT_PATH_MODE_PROGRAM NEVER этого не отменяет. Так WebKit
# получал glib-compile-resources, xmllint, icu-config из stage/root/system/bin.
set(CMAKE_IGNORE_PATH "$SYSDIR/bin;$SYSDIR/sbin")
# Хвост каждой строки связывания C++: наша libc++. Через обычные доводы
# связывания не задать — WebKit их перетирает. Добавки для отдельных
# библиотек (libsharpyuv, libintl) — на этапе зависимостей.
set(CMAKE_CXX_STANDARD_LIBRARIES "-L$CXX18/lib $CXXLIBS" CACHE STRING "")
EOF

# --- Meson --------------------------------------------------------------------
# sys_root — промежуточный корень: в описаниях pkg-config пути вида
# /system/..., к ним надо приписать stage/root.
cat > "$TC/ohos.cross" <<EOF
# Порождено scripts/toolchain.sh — не править.
[binaries]
c = ['$CLANG', '--target=$TARGET', '--sysroot=$SYSROOT', '-resource-dir=$RTDIR', '-B$BDIR']
cpp = ['$CLANGXX', '--target=$TARGET', '--sysroot=$SYSROOT', '-resource-dir=$RTDIR', '-B$BDIR']
ar = '/usr/bin/llvm-ar-18'
strip = '/usr/bin/llvm-strip-18'
ranlib = '/usr/bin/llvm-ranlib-18'
pkg-config = 'pkg-config'

[properties]
sys_root = '$STAGE'
pkg_config_libdir = '$SYSDIR/lib64/pkgconfig'
needs_exe_wrapper = true

[built-in options]
prefix = '$ROOT'
libdir = 'lib64'
c_args = ['-O2', '-fPIC', '-I$SHIM', '-I$SYSDIR/include']
cpp_args = ['-O2', '-fPIC', '-I$SHIM', '-I$SYSDIR/include',
            '-nostdinc++', '-isystem', '$CXX18/include/c++/v1']
c_link_args = ['-fuse-ld=lld-18', '--unwindlib=none', '-L$SYSDIR/lib64',
               '-Wl,-rpath-link,$SYSROOT/usr/lib/$TARGET']
cpp_link_args = ['-fuse-ld=lld-18', '--unwindlib=none', '-nostdlib++',
                 '-L$SYSDIR/lib64', '-L$CXX18/lib',
                 '-Wl,-rpath-link,$SYSROOT/usr/lib/$TARGET', '-Wl,-rpath-link,$CXX18/lib',
                 '-lc++', '-lc++abi', '-lunwind']

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF

# --- configure ----------------------------------------------------------------
cat > "$TC/autotools.env" <<EOF
# Порождено scripts/toolchain.sh — не править. Подключать: . build/toolchain/autotools.env
export CC="$CLANG $OH"
export CXX="$CLANGXX $OH $CXXSTD"
export AR=llvm-ar-18
export RANLIB=llvm-ranlib-18
export STRIP=llvm-strip-18
export NM=llvm-nm-18
export CFLAGS="$CFLAGS_COMMON"
export CXXFLAGS="$CFLAGS_COMMON"
export LDFLAGS="$OHLINK $CXXLINK $CXXLIBS"
export PKG_CONFIG_SYSROOT_DIR="$STAGE"
export PKG_CONFIG_LIBDIR="$SYSDIR/lib64/pkgconfig"
export PKG_CONFIG_PATH="$SYSDIR/lib64/pkgconfig"
EOF

say "описания цепочки сборки: build/toolchain/"
ls -1 "$TC" | sed 's/^/    /'
