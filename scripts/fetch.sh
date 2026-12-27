#!/usr/bin/env bash
# Скачивание и распаковка исходников по sources.list.
#
#   scripts/fetch.sh                 все группы
#   scripts/fetch.sh base net        только эти группы
#   scripts/fetch.sh --list          показать, что есть и что уже скачано
#
# Переменные:
#   MIRROR=/mnt/ohos/wpe/src   сначала брать свёртки из этого каталога
#                              (прежняя сборка), а не из сети
#   SRC=...                    куда класть (по умолчанию <репозиторий>/src)
#   STRICT=1                   не принимать свёртки без записанной суммы
#
# Контрольные суммы: sources.sha256. Если для свёртки суммы ещё нет,
# она вычисляется и дописывается в файл — его нужно закоммитить.
# Если сумма есть и не совпала, скрипт останавливается.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LIST=$ROOT/sources.list
SUMS=$ROOT/sources.sha256
SRC=${SRC:-$ROOT/src}
DL=$SRC/.download
MIRROR=${MIRROR:-}
STRICT=${STRICT:-0}

say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }

for t in curl sha256sum tar xz bzip2 gzip; do
    command -v "$t" >/dev/null || die "нет программы $t"
done
[ -f "$LIST" ] || die "нет $LIST"
touch "$SUMS"

# Строки списка без пояснений и пустых строк.
entries() { grep -v -e '^\s*#' -e '^\s*$' "$LIST"; }

known_sum() { awk -v f="$1" '$2 == f { print $1 }' "$SUMS"; }

if [ "${1:-}" = "--list" ]; then
    printf '%-10s %-18s %-10s %s\n' ГРУППА ИМЯ ВЕРСИЯ СОСТОЯНИЕ
    entries | while read -r grp name ver dir file url; do
        st="нет"
        [ -f "$DL/$file" ] && st="скачан"
        [ -f "$SRC/$dir/.oneir-extracted" ] && st="распакован"
        [ -n "$(known_sum "$file")" ] || st="$st, суммы нет"
        printf '%-10s %-18s %-10s %s\n' "$grp" "$name" "$ver" "$st"
    done
    exit 0
fi

WANT=" $* "
want() { [ "$WANT" = "  " ] || [[ "$WANT" == *" $1 "* ]]; }

# Проверка: все названные группы существуют.
for g in "$@"; do
    entries | awk '{print $1}' | grep -qx "$g" || die "нет группы «$g» в sources.list"
done

mkdir -p "$DL"
added=0

while read -r grp name ver dir file url; do
    want "$grp" || continue

    # 1. Получить свёртку.
    if [ ! -f "$DL/$file" ]; then
        if [ -n "$MIRROR" ] && [ -f "$MIRROR/$file" ]; then
            say "$name $ver: беру из $MIRROR"
            cp "$MIRROR/$file" "$DL/$file.part"
        else
            say "$name $ver: скачиваю"
            curl -fL --retry 3 --connect-timeout 30 -o "$DL/$file.part" "$url" \
                || { rm -f "$DL/$file.part"; die "не скачался $url"; }
        fi
        mv "$DL/$file.part" "$DL/$file"
    fi

    # 2. Проверить сумму.
    have=$(sha256sum "$DL/$file" | awk '{print $1}')
    want_sum=$(known_sum "$file")
    if [ -z "$want_sum" ]; then
        [ "$STRICT" = 1 ] && die "$file: суммы нет в sources.sha256 (STRICT=1)"
        echo "$have  $file" >> "$SUMS"
        warn "$file: суммы не было, записал $have"
        added=$((added + 1))
    elif [ "$want_sum" != "$have" ]; then
        die "$file: сумма не совпала
    ожидалась $want_sum
    получена  $have
Удалите $DL/$file и скачайте заново."
    fi

    # 3. Распаковать начисто (если ещё не распаковано этим скриптом).
    if [ ! -f "$SRC/$dir/.oneir-extracted" ]; then
        rm -rf "${SRC:?}/$dir"
        tar -C "$SRC" -xf "$DL/$file"
        [ -d "$SRC/$dir" ] || die "после распаковки $file нет каталога $dir"
        echo "$name $ver $have" > "$SRC/$dir/.oneir-extracted"
        say "$name $ver: распакован в src/$dir"
    fi
done < <(entries)

# Порядок строк в файле сумм — по имени, чтобы правки были читаемы.
sort -k2 -o "$SUMS" "$SUMS"

say "готово"
[ "$added" -gt 0 ] && warn "в sources.sha256 добавлено записей: $added — проверьте и закоммитьте"
exit 0
