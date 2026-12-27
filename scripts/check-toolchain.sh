#!/usr/bin/env bash
# Этап 3в. Проверка цепочки: собрать «привет» на C и на C++ под OpenHarmony.
# Запускается внутри контейнера: ./wpe.sh toolchain-check
#
# Результат — build/toolchain-test/hello-c и hello-cxx. Запуск на стенде:
# ./wpe.sh smoke (снаружи контейнера, через hdc).

set -euo pipefail
. "$REPO/scripts/env.sh"

OUT=$BUILD/toolchain-test
mkdir -p "$OUT"

cat > "$OUT/hello.c" <<'EOF'
#include <stdio.h>
#include <sys/socket.h>
#include <linux/socket.h>   /* проверка подкладки: без неё — redefinition */
int main(void) { printf("hello-c: musl работает\n"); return 0; }
EOF

cat > "$OUT/hello.cpp" <<'EOF'
#include <cstdio>
#include <expected>
#include <ranges>
#include <stdexcept>
#include <string>
#include <vector>
// C++23 — ради него и нужна libc++ 18: WebKit 2.54 требует std::expected.
static std::expected<int, std::string> half(int v) {
    if (v % 2) return std::unexpected("нечётное");
    return v / 2;
}
int main() {
    std::vector<int> v{1, 2, 3, 4, 5, 6};
    int sum = 0;
    for (int x : v | std::views::filter([](int x) { return x % 2 == 0; })) sum += x;
    auto r = half(sum);
    try { throw std::runtime_error("исключение поймано"); }
    catch (const std::exception& e) {
        std::printf("hello-cxx: libc++ %d, сумма чётных %d, половина %d, %s\n",
                    _LIBCPP_VERSION, sum, r.value_or(-1), e.what());
    }
    return 0;
}
EOF

say "C"
"$CLANG" $OH $CFLAGS_COMMON $OHLINK -o "$OUT/hello-c" "$OUT/hello.c"
file -b "$OUT/hello-c" | cut -d, -f1-2,4-5

say "C++ (libc++ 18)"
[ -f "$CXX18/lib/libc++.so" ] || die "нет libc++ 18 — сначала ./wpe.sh libcxx"
"$CLANGXX" $OH $CFLAGS_COMMON $CXXSTD -std=c++23 $OHLINK $CXXLINK \
    -o "$OUT/hello-cxx" "$OUT/hello.cpp" $CXXLIBS
file -b "$OUT/hello-cxx" | cut -d, -f1-2,4-5

say "зависимости hello-cxx"
llvm-readelf-18 -d "$OUT/hello-cxx" | awk '/NEEDED/ {gsub(/[][]/, "", $NF); print "    " $NF}'
llvm-readelf-18 -l "$OUT/hello-cxx" | awk '/interpreter/ {gsub(/[][]/, "", $NF); print "    загрузчик: " $NF}'

if llvm-readelf-18 -d "$OUT/hello-cxx" | grep -q 'libc++_shared'; then
    die "hello-cxx тянет libc++_shared.so от OpenHarmony — цепочка настроена неверно"
fi
say "цепочка работает. Запуск на стенде: ./wpe.sh smoke"
