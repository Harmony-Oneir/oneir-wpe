#!/usr/bin/env bash
# Точка входа. Запускается на Linux-машине сборки, не в контейнере.
#
#   ./wpe.sh image            собрать docker-образ                    (этап 2)
#   ./wpe.sh check            проверить образ и подключённые каталоги (этап 2)
#   ./wpe.sh toolchain        описания перекрёстной сборки            (этап 3)
#   ./wpe.sh libcxx           libc++ 18                               (этап 3)
#   ./wpe.sh toolchain-check  собрать «привет» на C и C++             (этап 3)
#   ./wpe.sh smoke            запустить «привет» на стенде через hdc  (этап 3)
#   ./wpe.sh deps [группа…]   зависимости в stage/root/system         (этап 4)
#   ./wpe.sh deps-check       собрать проверки зависимостей           (этап 4)
#   ./wpe.sh engine           WPE WebKit в stage/root/system          (этап 5)
#   ./wpe.sh engine-check     собрать wpe-smoke                       (этап 5)
#   ./wpe.sh engine-smoke [url]  загрузить страницу на стенде         (этап 5)
#   ./wpe.sh shell            войти в оболочку контейнера
#   ./wpe.sh run КОМ…         выполнить команду в контейнере

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd)/config.sh"

die() { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }

command -v docker >/dev/null || die "нет docker"
[ -d "$NDK/sysroot" ] || die "нет пакета разработчика: $NDK/sysroot (задайте NDK=...)"

# Каталоги подключаются под теми же путями, что и снаружи: пути, вшитые
# при сборке в файлы .pc и журналы, тогда одинаковы внутри и снаружи.
# Пакет разработчика и дерево oneir — только для чтения.
mounts=(-v "$REPO:$REPO" -v "$NDK:$NDK:ro")
[ -d "$TREE" ] && mounts+=(-v "$TREE:$TREE:ro")

# --user — чтобы файлы принадлежали вам, а не root.
# HOME=/tmp — домашнего каталога в контейнере нет, а meson и pip туда пишут.
run() {
    local tty=()
    [ -t 0 ] && [ -t 1 ] && tty=(-it)
    docker run --rm ${tty[@]+"${tty[@]}"} "${mounts[@]}" \
        --user "$(id -u):$(id -g)" -e HOME=/tmp \
        -e REPO="$REPO" -e NDK="$NDK" -e TREE="$TREE" \
        -e FORCE -e FRESH -e CONFIGURE_ONLY -e JOBS \
        -w "$REPO" "$IMAGE" "$@"
}

have_image() { docker image inspect "$IMAGE" >/dev/null 2>&1; }

case "${1:-}" in
    image) docker build -t "$IMAGE" "$REPO/docker" ;;
    check) have_image || docker build -t "$IMAGE" "$REPO/docker"
           run bash scripts/check-image.sh ;;
    shell) have_image || docker build -t "$IMAGE" "$REPO/docker"
           run bash ;;
    toolchain)       run bash scripts/toolchain.sh ;;
    libcxx)          run bash scripts/build-libcxx.sh ;;
    toolchain-check) run bash scripts/check-toolchain.sh ;;
    smoke)           bash "$REPO/scripts/smoke.sh" ;;
    deps)            shift; run bash scripts/deps.sh "$@" ;;
    deps-check)      run bash scripts/check-deps.sh ;;
    engine)          run bash scripts/build-engine.sh ;;
    engine-check)    run bash scripts/check-engine.sh ;;
    engine-smoke)    shift; bash "$REPO/scripts/smoke-engine.sh" "$@" ;;
    run)   shift; run "$@" ;;
    *)     sed -n '2,18p' "$0"; exit 1 ;;
esac
