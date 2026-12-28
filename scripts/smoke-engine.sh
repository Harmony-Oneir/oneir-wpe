#!/usr/bin/env bash
# Этап 5б. Запуск wpe-smoke на стенде. Выполняется СНАРУЖИ контейнера:
#   ./wpe.sh engine-smoke [адрес]
#
# Всё кладётся во временный каталог на стенде (/data/local/tmp/oneir-wpe-engine):
# движок, библиотеки из stage, libc++ 18, процессы движка, дополнение TLS.
#
# Одно место в /system всё же нужно: путь к процессам движка (WPEWebProcess,
# WPENetworkProcess) вшит при сборке — /system/libexec/wpe-webkit-2.0, а в
# выпускной сборке WebKit переменную WEBKIT_EXEC_PATH не слушает. Поэтому
# там создаётся пустой каталог, и на время проверки к нему подключается
# (mount --bind) временный. После проверки подключение снимается, каталог
# остаётся пустым — это и есть место, куда движок встанет при укладке.
#
# KEEP=1 — не убирать временный каталог (для разбора).

set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/config.sh"

die() { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }
say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }

URL=${1:-https://example.com/}
SMOKE=$REPO/build/engine-test/wpe-smoke
SYSDIR=$REPO/stage/root/system
CXX18=$REPO/stage/libcxx18
[ -x "$SMOKE" ] || die "нет build/engine-test/wpe-smoke — сначала ./wpe.sh engine-check"

case "$HDC" in /*) ;; */*) HDC=$TREE/$HDC ;; esac
command -v "$HDC" >/dev/null || die "нет hdc: $HDC"
HDC_LIBS=""
IFS=: read -r -a _libs <<< "${LIBS:-}"
for l in ${_libs[@]+"${_libs[@]}"}; do
    [ -n "$l" ] || continue
    case "$l" in /*) ;; *) l=$TREE/$l ;; esac
    HDC_LIBS=${HDC_LIBS:+$HDC_LIBS:}$l
done
h() { LD_LIBRARY_PATH=${HDC_LIBS}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} "$HDC" -t "$HDC_TARGET" "$@"; }
send() { h file send "$(readlink -f "$1")" "$2" >/dev/null || die "не отправился $1"; }

D=/data/local/tmp/oneir-wpe-engine
EXEC=/system/libexec/wpe-webkit-2.0

say "стенд $HDC_TARGET, каталог $D"
h shell "umount $EXEC 2>/dev/null; rm -rf $D; mkdir -p $D/lib $D/libexec $D/gio-modules $D/home $D/run" >/dev/null

say "библиотеки"
# Библиотеки из stage под именами, которые ищет загрузчик: libglib-2.0.so.0,
# libicuuc.so.74, libWPEWebKit-2.0.so.1 — это имена вида lib*.so.<число>
# (ссылка или сам файл); отправляется настоящий файл под этим именем.
n=0
for f in "$SYSDIR"/lib64/lib*.so.*; do
    [[ "$(basename "$f")" =~ ^lib.*\.so\.[0-9]+$ ]] || continue
    send "$f" "$D/lib/$(basename "$f")"; n=$((n + 1))
done
for f in libc++.so.1 libc++abi.so.1 libunwind.so.1; do send "$CXX18/lib/$f" "$D/lib/$f"; n=$((n + 1)); done
echo "    отправлено: $n"
send "$SYSDIR/lib64/gio/modules/libgioopenssl.so" "$D/gio-modules/libgioopenssl.so"
send "$SYSDIR/libexec/wpe-webkit-2.0/WPEWebProcess" "$D/libexec/WPEWebProcess"
send "$SYSDIR/libexec/wpe-webkit-2.0/WPENetworkProcess" "$D/libexec/WPENetworkProcess"
send "$SMOKE" "$D/wpe-smoke"

fc=$(mktemp)
cat > "$fc" <<FC
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <dir>/system/fonts</dir>
  <cachedir>$D/home/fc-cache</cachedir>
</fontconfig>
FC
send "$fc" "$D/fonts.conf"; rm -f "$fc"

# Ссылки на системное под именами, которых в образе oneir нет (см. README,
# заметки этапа 4).
h shell "cd $D/lib && ln -sf /system/lib64/chipset-sdk-sp/libshared_libz.z.so libz.so && \
         ln -sf /system/lib64/libEGL.so libEGL.so.1 && ln -sf /system/lib64/libGLESv3.so libGLESv2.so.2 && \
         chmod 755 $D/wpe-smoke $D/libexec/*" >/dev/null

say "процессы движка → $EXEC (mount --bind)"
h shell "mount -o remount,rw / && mkdir -p $EXEC && mount --bind $D/libexec $EXEC && ls $EXEC"

say "wpe-smoke $URL"
# NEED_OPENGL=1 — EGL через Mesa zink (процессам движка передаётся по
# наследству). /system/lib64/ndk — там libqos.so, нужная libgallium.
h shell "cd $D && env LANG=C.UTF-8 NEED_OPENGL=1 \
    LD_LIBRARY_PATH=$D/lib:/system/lib64/ndk \
    GIO_MODULE_DIR=$D/gio-modules SSL_CERT_FILE=/system/etc/ssl/certs/cacert.pem \
    FONTCONFIG_FILE=$D/fonts.conf HOME=$D/home XDG_CACHE_HOME=$D/home/.cache \
    XDG_DATA_HOME=$D/home/.local/share XDG_RUNTIME_DIR=$D/run \
    ./wpe-smoke '$URL' 2>&1" || true

say "уборка"
if [ "${KEEP:-0}" = 1 ]; then
    h shell "umount $EXEC" >/dev/null || true
    echo "    KEEP=1: $D оставлен"
else
    h shell "umount $EXEC; rm -rf $D" >/dev/null || true
fi
