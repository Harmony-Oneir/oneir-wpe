#!/usr/bin/env bash
# Этап 3б. Стандартная библиотека C++ 18: libc++, libc++abi, libunwind.
# Запускается внутри контейнера: ./wpe.sh libcxx
#
# Ставится в stage/libcxx18, а не в stage/root/system — см. scripts/env.sh.

set -euo pipefail
. "$REPO/scripts/env.sh"

[ -f "$TC/ohos-bootstrap.toolchain.cmake" ] || die "нет описаний цепочки — сначала ./wpe.sh toolchain"

if done_already libcxx18 && [ "${FORCE:-0}" != 1 ]; then
    warn "libc++ уже собрана (FORCE=1 — собрать заново)"
    exit 0
fi

bash "$REPO/scripts/patches.sh" prepare llvm-project
SRC=$WS/llvm-project
[ -d "$SRC/runtimes" ] || die "нет $SRC/runtimes"

say "libc++ $(awk '{print $2}' "$REPO/third_party/llvm-project/.oneir-source")"
rm -rf "$BLD/libcxx18" "$CXX18"
mkdir -p "$LOGS"; : > "$LOGS/libcxx18.log"

# LLVM_INCLUDE_TESTS/DOCS=OFF: в репозитории LLVM урезан до runtimes и
# библиотек, без llvm/utils — с включёнными тестами настройка ищет llvm-lit.
run_logged libcxx18 \
cmake -S "$SRC/runtimes" -B "$BLD/libcxx18" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TC/ohos-bootstrap.toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$CXX18" \
    -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLIBCXX_CXX_ABI=libcxxabi \
    -DLIBCXX_HAS_MUSL_LIBC=ON \
    -DLIBCXX_ENABLE_SHARED=ON  -DLIBCXX_ENABLE_STATIC=ON \
    -DLIBCXXABI_ENABLE_SHARED=ON -DLIBCXXABI_ENABLE_STATIC=ON \
    -DLIBUNWIND_ENABLE_SHARED=ON -DLIBUNWIND_ENABLE_STATIC=ON \
    -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
    -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
    -DLIBCXXABI_INCLUDE_TESTS=OFF -DLIBUNWIND_INCLUDE_TESTS=OFF
run_logged libcxx18 ninja -C "$BLD/libcxx18" -j"$JOBS" install
mark_done libcxx18

say "libc++ 18: stage/libcxx18"
ls -1 "$CXX18/lib" | grep -E '\.so(\.|$)' | sed 's/^/    /'
