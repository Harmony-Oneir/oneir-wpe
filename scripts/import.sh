#!/usr/bin/env bash
# Импорт исходников в репозиторий (версия 5): распаковать свёртку в third_party/<имя>/
# и сделать отдельный коммит. Работает на macOS и Linux.
#
#   scripts/import.sh ~/Downloads             все, что найдутся в папке
#   scripts/import.sh ~/Downloads glib libsoup  только названные
#   scripts/import.sh --list ~/Downloads      что есть, чего нет
#
# Свёртки ищутся в папке по имени файла из sources.list.
# Контрольные суммы — sources.sha256: если суммы нет, она записывается
# (и попадает в тот же коммит), если есть и не совпала — остановка.
#
# Уже импортированное (та же версия в third_party/<имя>/.oneir-source)
# пропускается. Чтобы обновить версию: поправить sources.list, скачать
# новую свёртку и запустить снова — каталог заменится, коммит покажет
# разницу между версиями.

set -euo pipefail
trap 'printf "\033[1;31mОШИБКА: сбой в строке %s: %s\033[0m\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LIST=$ROOT/sources.list
SUMS=$ROOT/sources.sha256
TP=$ROOT/third_party

say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }

if command -v sha256sum >/dev/null; then sha() { sha256sum "$1" | awk '{print $1}'; }
else sha() { shasum -a 256 "$1" | awk '{print $1}'; }; fi

entries()   { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$LIST"; }
known_sum() { awk -v f="$1" '$2 == f { print $1 }' "$SUMS"; }

LISTMODE=0
[ "${1:-}" = "--list" ] && { LISTMODE=1; shift; }
DL=${1:-}; [ -n "$DL" ] || die "укажите папку со свёртками: scripts/import.sh ~/Downloads"
[ -d "$DL" ] || die "нет папки $DL"
shift
WANT=" $* "
want() { [ "$WANT" = "  " ] || [[ "$WANT" == *" $1 "* ]]; }

for n in "$@"; do
    entries | awk '{print $2}' | grep -qx "$n" || die "нет «$n» в sources.list"
done

if [ "$LISTMODE" = 1 ]; then
    entries | while read -r grp name ver dir file url; do
        st="не скачан"; [ -f "$DL/$file" ] && st="скачан"
        if [ -f "$TP/$name/.oneir-source" ]; then
            v=$(awk '{print $2}' "$TP/$name/.oneir-source")
            if git -C "$ROOT" ls-files --error-unmatch "third_party/$name/.oneir-source" >/dev/null 2>&1 \
               && [ -z "$(git -C "$ROOT" status --porcelain -- "third_party/$name")" ]; then
                st="$st, закоммичен: $v"
            else
                st="$st, НЕ закоммичен (недоделан): $v"
            fi
        fi
        printf '%-10s %-18s %-10s %s\n' "$grp" "$name" "$ver" "$st"
    done
    exit 0
fi

command -v git >/dev/null || die "нет git"
git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1 || die "$ROOT — не git-репозиторий (сделайте git init)"
touch "$SUMS"

# Различает ли файловая система регистр.
CASE_SENSITIVE=1
probe=$ROOT/.case-probe-$$
touch "$probe-a"; [ -e "$probe-A" ] && CASE_SENSITIVE=0; rm -f "$probe-a"
[ "${CASE_CHECK:-0}" = 1 ] && CASE_SENSITIVE=0   # проверять всегда
[ "$CASE_SENSITIVE" = 0 ] && warn "файловая система не различает регистр — проверяю каждую свёртку на совпадающие имена"

# Что не берём из свёрток (пути от корня свёртки). Справки WebKit
# сгенерированы и содержат имена, различающиеся только регистром
# (KEY_A/KEY_a), а для сборки не нужны.
excludes_for() {
    case "$1" in
        wpewebkit) echo "Documentation" ;;
        *) ;;
    esac
}

# Из LLVM берём только то, что нужно для libc++/libc++abi/libunwind.
LLVM_KEEP="runtimes cmake libcxx libcxxabi libunwind llvm/cmake llvm/utils/lit llvm/utils/llvm-lit"

missing=()
done_count=0

while read -r grp name ver dir file url; do
    want "$name" || continue
    dst=$TP/$name

    # Пропускаем, только если эта версия уже закоммичена и не тронута.
    # Недоделанный импорт (упал на середине) переделывается начисто.
    if [ -f "$dst/.oneir-source" ] && [ "$(awk '{print $2}' "$dst/.oneir-source")" = "$ver" ] \
       && git -C "$ROOT" ls-files --error-unmatch "third_party/$name/.oneir-source" >/dev/null 2>&1 \
       && [ -z "$(git -C "$ROOT" status --porcelain -- "third_party/$name")" ]; then
        continue
    fi
    if [ -e "$dst" ] && ! git -C "$ROOT" ls-files --error-unmatch "third_party/$name/.oneir-source" >/dev/null 2>&1; then
        warn "$name: остался недоделанный импорт — переделываю"
        git -C "$ROOT" reset -q -- "third_party/$name" 2>/dev/null || true
    fi
    if [ ! -f "$DL/$file" ]; then
        if [ -d "$DL/$dir" ]; then
            # Свёртки нет, но есть уже распакованная папка: берём её как есть.
            # Суммы проверить нельзя, и на диске без учёта регистра она могла
            # распаковаться с потерями — поэтому лучше держать свёртку.
            say "$name $ver (из папки $dir, без проверки суммы)"
            warn "$name: нет свёртки $file — беру распакованную папку, сумму не проверить"
            rm -rf "$dst"; mkdir -p "$TP"
            cp -R "$DL/$dir" "$dst"
            printf '%s %s %s %s\n' "$name" "$ver" "из-папки" "$url" > "$dst/.oneir-source"
            find "$dst" \( -name .DS_Store -o -name "._*" \) -type f -delete   # мусор Finder
            git -C "$ROOT" add -f -A -- "third_party/$name"
            git -C "$ROOT" commit -q -m "Импорт $name $ver" \
                -m "Из распакованной папки $dir, сумма свёртки не проверена" -m "Адрес: $url"
            say "$name $ver: закоммичен ($(du -sh "$dst" | awk '{print $1}'))"
            done_count=$((done_count + 1))
            continue
        fi
        missing+=("$file  ←  $url")
        continue
    fi

    say "$name $ver"

    # Места нужно примерно: распакованное (до 10 размеров свёртки) + объекты git.
    need_kb=$(( $(du -k "$DL/$file" | awk '{print $1}') * 12 ))
    free_kb=$(df -Pk "$ROOT" | awk 'NR==2 {print $4}')
    if [ "$free_kb" -lt "$need_kb" ]; then
        die "мало места: свободно $((free_kb/1024)) МБ, для $name нужно около $((need_kb/1024)) МБ"
    fi

    # 1. Сумма (новая записывается только после удачной распаковки).
    have=$(sha "$DL/$file")
    want_sum=$(known_sum "$file")
    if [ -n "$want_sum" ] && [ "$want_sum" != "$have" ]; then
        die "$file: сумма не совпала
    ожидалась $want_sum
    получена  $have"
    fi

    # 2. Что распаковывать.
    members=()
    if [ "$name" = llvm-project ]; then
        listing=$(tar -tf "$DL/$file" | sed 's|/$||')
        for m in $LLVM_KEEP; do
            if grep -qx "$dir/$m" <<<"$listing"; then members+=("$dir/$m")
            else warn "в свёртке нет $dir/$m — пропускаю"; fi
        done
    fi

    excl=()
    excl_pfx=""
    for e in $(excludes_for "$name"); do
        excl+=(--exclude "$dir/$e")
        excl_pfx="$excl_pfx $dir/$e"
    done

    # 3. Совпадение имён без учёта регистра.
    if [ "$CASE_SENSITIVE" = 0 ]; then
        # LC_ALL=C: в WebKit есть имена не в UTF-8, на них tr/sort мака падают.
        # awk вместо head: head закрывает трубу раньше времени, и pipefail
        # молча обрывал скрипт.
        clash=$(tar -tf "$DL/$file" ${members[@]+"${members[@]}"} \
                | LC_ALL=C sed 's|/$||' | LC_ALL=C awk -v pfx="$excl_pfx" '
                    BEGIN { n = split(tolower(pfx), p, " ") }
                    { l = tolower($0)
                      for (i = 1; i <= n; i++)
                          if (l == p[i] || index(l, p[i] "/") == 1) next
                      print }' | LC_ALL=C tr '[:upper:]' '[:lower:]' \
                | LC_ALL=C sort | LC_ALL=C uniq -d | awk 'NR <= 20') \
            || die "$file: не удалось проверить имена в свёртке"
        if [ -n "$clash" ]; then
            die "$file: есть имена, различающиеся только регистром — на этом диске они затрут друг друга:
$clash
Создайте для репозитория том с учётом регистра (Дисковая утилита → APFS, чувствительный к регистру) и работайте там."
        fi
    fi

    # 4. Распаковать начисто.
    tmp=$TP/.import-$$
    rm -rf "$tmp"; mkdir -p "$tmp"
    tar -C "$tmp" ${excl[@]+"${excl[@]}"} -xf "$DL/$file" ${members[@]+"${members[@]}"}
    [ -d "$tmp/$dir" ] || die "после распаковки $file нет каталога $dir"
    if [ "$name" = llvm-project ]; then
        # Тесты не собираем, а весят они больше всего остального.
        rm -rf "$tmp/$dir/libcxx/test" "$tmp/$dir/libcxxabi/test" "$tmp/$dir/libunwind/test"
    fi
    rm -rf "$dst"
    mkdir -p "$TP"
    mv "$tmp/$dir" "$dst"
    rm -rf "$tmp"
    printf '%s %s %s %s\n' "$name" "$ver" "$have" "$url" > "$dst/.oneir-source"

    # 5. Крупные файлы: GitHub не примет больше 100 МБ, предупреждает с 50 МБ.
    big=$(find "$dst" -type f -size +50M 2>/dev/null || true)
    [ -n "$big" ] && warn "файлы больше 50 МБ:
$big"
    huge=$(find "$dst" -type f -size +100M 2>/dev/null || true)
    [ -n "$huge" ] && die "файлы больше 100 МБ, GitHub их не примет:
$huge"

    if [ -z "$want_sum" ]; then
        echo "$have  $file" >> "$SUMS"
        sort -k2 -o "$SUMS" "$SUMS"
        warn "$file: суммы не было, записал $have"
    fi

    # 6. Коммит. -f: в свёртках бывают свои .gitignore, они не должны
    #    выкидывать файлы исходников.
    find "$dst" \( -name .DS_Store -o -name "._*" \) -type f -delete   # мусор Finder
            git -C "$ROOT" add -f -A -- "third_party/$name"
    git -C "$ROOT" add -- sources.sha256
    ex_note="без: $(excludes_for "$name")"; [ "$ex_note" = "без: " ] && ex_note="целиком"
    [ "$name" = llvm-project ] && ex_note="только: $LLVM_KEEP (без тестов)"
    git -C "$ROOT" commit -q -m "Импорт $name $ver" \
        -m "Свёртка: $file" -m "Адрес: $url" -m "sha256: $have" -m "Взято: $ex_note"
    say "$name $ver: закоммичен ($(du -sh "$dst" | awk '{print $1}'))"
    done_count=$((done_count + 1))
done < <(entries)

say "импортировано: $done_count"
if [ ${#missing[@]} -gt 0 ]; then
    warn "не найдены в $DL:"
    printf '    %s\n' "${missing[@]}" >&2
fi