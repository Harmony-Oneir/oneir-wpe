# Общая среда сборки. Подключается скриптами внутри контейнера:
#   . "$REPO/scripts/env.sh"
# Ничего не создаёт и не запускает — только переменные и помощники.

. "$REPO/config.sh"

# --- Где что лежит ------------------------------------------------------------
SYSROOT=$NDK/sysroot            # musl и заголовки NDK
BUILD=$REPO/build               # всё временное (не в git)
WS=$BUILD/src                   # рабочие копии: выпуск + патчи
BLD=$BUILD/obj                  # каталоги сборки
TC=$BUILD/toolchain             # порождённые описания цепочки сборки
LOGS=$BUILD/logs
STAMPS=$BUILD/stamps
SHIM=$REPO/toolchain/shim       # подкладки под изъяны заголовков

ROOT=/system                    # куда всё встанет НА УСТРОЙСТВЕ
STAGE=$REPO/stage/root          # промежуточный корень
SYSDIR=$STAGE$ROOT              # stage/root/system

# Своя libc++ 18 ставится отдельно, не в /system: там уже лежит libc++.so от
# OpenHarmony, и установка затёрла бы её. На устройство её файлы переносит
# этап укладки — по именам, которые с системными не сталкиваются
# (libc++.so.1 против libc++.so).
CXX18=$REPO/stage/libcxx18

JOBS=${JOBS:-$(nproc)}

# --- Средства -----------------------------------------------------------------
CLANG=/usr/bin/clang-18
CLANGXX=/usr/bin/clang++-18

# Подставной каталог времени исполнения clang: заголовки clang 18 и
# libclang_rt.builtins.a из пакета OpenHarmony (она на C и совместима).
RTDIR=$TC/clang-rt
# Пустые crtbegin*.o/crtend*.o: clang ищет их по имени, а musl в OpenHarmony
# запускает начальные действия через .init_array, и содержать им нечего.
BDIR=$TC/crt

# --- Наборы доводов -----------------------------------------------------------
OH="--target=$TARGET --sysroot=$SYSROOT -resource-dir=$RTDIR -B$BDIR"
# Каталога $NDK/llvm/lib/$TARGET здесь намеренно нет: там лежит
# libc++_shared.so от OpenHarmony (15-й версии), и сборщик связей хватал бы её.
OHLINK="-fuse-ld=lld-18 --unwindlib=none -L$SYSDIR/lib64 -Wl,-rpath-link,$SYSROOT/usr/lib/$TARGET"
CFLAGS_COMMON="-O2 -fPIC -I$SHIM -I$SYSDIR/include"
# -nostdinc++ / -nostdlib++ отрезают стандартную библиотеку C++ OpenHarmony
# целиком. -stdlib=libc++ нельзя: для этой цели он подставляет их
# libc++_shared.so.
CXXSTD="-nostdinc++ -isystem $CXX18/include/c++/v1"
CXXLINK="-nostdlib++ -L$CXX18/lib -Wl,-rpath-link,$CXX18/lib"
CXXLIBS="-lc++ -lc++abi -lunwind"

# --- Помощники ----------------------------------------------------------------
say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }

done_already() { [ -f "$STAMPS/$1" ]; }
mark_done()    { mkdir -p "$STAMPS"; date > "$STAMPS/$1"; }

# run_logged ИМЯ команда… — вывод в $LOGS/ИМЯ.log, при ошибке — хвост журнала.
run_logged() {
    local name=$1; shift
    mkdir -p "$LOGS"
    echo "+ $*" >> "$LOGS/$name.log"
    if ! "$@" >> "$LOGS/$name.log" 2>&1; then
        echo; tail -40 "$LOGS/$name.log"
        die "шаг «$name» не прошёл, журнал: build/logs/$name.log"
    fi
}
