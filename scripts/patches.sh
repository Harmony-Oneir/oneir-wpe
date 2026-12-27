#!/usr/bin/env bash
# Наши правки к исходникам — набором патчей.
#
#   third_party/<имя>/          чистый выпуск, не правим
#   patches/<имя>/NNNN-*.patch  наши правки, накладываются по порядку имён
#   build/src/<имя>/            рабочая копия: выпуск + патчи (не в git)
#
# Команды:
#   scripts/patches.sh prepare [имя…]   подготовить рабочие копии (по умолчанию все)
#   scripts/patches.sh save имя         сохранить коммиты рабочей копии в patches/имя
#   scripts/patches.sh status           что с патчами и рабочими копиями
#
# Рабочая копия — отдельный git-репозиторий: выпуск лежит в нём коммитом
# с меткой upstream, каждый патч — отдельным коммитом поверх. Правка:
#
#   scripts/patches.sh prepare wpewebkit
#   cd build/src/wpewebkit
#   …правим…
#   git commit -am "Короткое описание" -m "Подробно: зачем и почему"
#   cd -
#   scripts/patches.sh save wpewebkit
#   git add patches/wpewebkit && git commit -m "wpewebkit: …"
#
# Исправить существующий патч: git commit --fixup / git rebase -i upstream
# в рабочей копии, затем save. save пересобирает весь набор из коммитов.
#
# prepare пересоздаёт копию, только если изменился выпуск или набор патчей.
# Незакоммиченные или несохранённые правки в копии он не затирает.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TP=$ROOT/third_party
PD=$ROOT/patches
WS=$ROOT/build/src

say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mОШИБКА: %s\033[0m\n' "$*" >&2; exit 1; }

if command -v sha256sum >/dev/null; then sha() { sha256sum | awk '{print $1}'; }
else sha() { shasum -a 256 | awk '{print $1}'; }; fi

# Внутренний git рабочей копии: без чужих настроек подписи и перехватчиков.
wgit() {
    # safe.directory: файлы копии могут принадлежать другому владельцу
    # (распаковка от root, контейнер под другим uid) — git тогда отказывается.
    git -C "$1" -c safe.directory='*' -c user.name="oneir-wpe" -c user.email="oneir-wpe@localhost" \
        -c commit.gpgsign=false -c core.hooksPath=/dev/null "${@:2}"
}

libs_all() { ls -1 "$TP" 2>/dev/null | while read -r d; do [ -d "$TP/$d" ] && echo "$d"; done; }

patch_list() { ls -1 "$PD/$1"/*.patch 2>/dev/null | sort || true; }

# Отпечаток: дерево выпуска в git + содержимое всех патчей.
fingerprint() {
    local lib=$1 tree
    tree=$(git -C "$ROOT" rev-parse "HEAD:third_party/$lib" 2>/dev/null || echo "нет-в-git")
    {
        echo "$tree"
        git -C "$ROOT" status --porcelain -- "third_party/$lib"
        for p in $(patch_list "$lib"); do basename "$p"; cat "$p"; done
    } | sha
}

# Есть ли в копии то, чего нет в patches/: незакоммиченное или коммиты,
# появившиеся после подготовки.
has_local_work() {
    local w=$1
    [ -d "$w/.git" ] || return 1
    [ -n "$(wgit "$w" status --porcelain)" ] && return 0
    [ "$(wgit "$w" rev-parse HEAD)" != "$(cat "$w/.git/oneir-prepared-head" 2>/dev/null)" ]
}

# Описание из начала патча (до первой строки diff), без строк вида From/Date.
patch_message() {
    awk '/^(diff --git |--- |Index: )/ { exit } { print }' "$1" \
        | sed -e '/^From [0-9a-f]\{40\} /d' -e '/^Date: /d' -e '/^From: /d' \
              -e 's/^Subject: \(\[PATCH[^]]*\] \)\{0,1\}//'
}

apply_one() {
    local w=$1 p=$2 name msg
    name=$(basename "$p" .patch)
    if ! wgit "$w" apply --whitespace=nowarn "$p" 2>/dev/null; then
        # Старые патчи без git бывают с потерянными пробелами в пустых
        # строках контекста — patch с допуском их принимает.
        if command -v patch >/dev/null && patch -d "$w" -p1 --forward -F2 --quiet --dry-run < "$p" >/dev/null 2>&1; then
            patch -d "$w" -p1 --forward -F2 --quiet < "$p" >/dev/null
            warn "$name: лёг только с допуском (patch -F2) — пересохраните набор (save)"
        else
            wgit "$w" apply --whitespace=nowarn --check "$p" || true
            die "$name не ложится на $(basename "$w")"
        fi
    fi
    msg=$(patch_message "$p")
    [ -n "$(printf '%s' "$msg" | tr -d '[:space:]')" ] || msg=$name
    wgit "$w" add -A
    wgit "$w" commit -q --allow-empty -F - <<EOF
$msg

Patch: $name
EOF
}

prepare() {
    local lib=$1 w=$WS/$1 fp
    [ -d "$TP/$lib" ] || die "нет third_party/$lib"
    fp=$(fingerprint "$lib")
    if [ -f "$w/.git/oneir-fingerprint" ] && [ "$(cat "$w/.git/oneir-fingerprint")" = "$fp" ]; then
        return 0
    fi
    if has_local_work "$w"; then
        die "$lib: в build/src/$lib есть несохранённые правки.
Сохраните их (scripts/patches.sh save $lib) или удалите копию вручную."
    fi
    local n; n=$(patch_list "$lib" | grep -c . || true)
    say "$lib: рабочая копия (патчей: $n)"
    rm -rf "$w"; mkdir -p "$w"
    # Копируем без служебного файла импорта.
    (cd "$TP/$lib" && tar -cf - --exclude=./.oneir-source .) | tar -C "$w" --no-same-owner -xf -
    wgit "$w" init -q
    # Свёртки бывают со своими .gitignore — в копии нужно видеть всё.
    # Следы meson в исходниках (замок подпроектов) правкой не считаются.
    printf '*\n!*\n.wraplock\n/subprojects/packagecache/\n' > "$w/.git/info/exclude"
    wgit "$w" add -A -f
    wgit "$w" commit -q -m "upstream: $(awk '{print $1, $2}' "$TP/$lib/.oneir-source" 2>/dev/null || echo "$lib")"
    wgit "$w" tag upstream
    for p in $(patch_list "$lib"); do apply_one "$w" "$p"; done
    wgit "$w" rev-parse HEAD > "$w/.git/oneir-prepared-head"
    echo "$fp" > "$w/.git/oneir-fingerprint"
}

slug() {
    # Имя файла из темы коммита: латиница, цифры, дефисы. Кириллица
    # отбрасывается; если ничего не осталось — «change».
    local s
    s=$(printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9' '-' | sed -e 's/--*/-/g' -e 's/^-//' -e 's/-$//' | cut -c1-50)
    s=$(printf '%s' "$s" | tr 'A-Z' 'a-z')
    [ -n "$s" ] && echo "$s" || echo "change"
}

save() {
    local lib=$1 w=$WS/$1
    [ -d "$w/.git" ] || die "нет рабочей копии build/src/$lib (сначала prepare)"
    [ -z "$(wgit "$w" status --porcelain)" ] || die "$lib: в копии есть незакоммиченное — сначала git commit в build/src/$lib"
    local commits; commits=$(wgit "$w" rev-list --reverse upstream..HEAD)
    mkdir -p "$PD/$lib"
    rm -f "$PD/$lib"/*.patch
    local i=0 c name subj
    for c in $commits; do
        i=$((i + 1))
        name=$(wgit "$w" log -1 --format=%B "$c" | sed -n 's/^Patch: //p' | tail -1)
        name=${name#[0-9][0-9][0-9][0-9]-}
        if [ -z "$name" ]; then
            subj=$(wgit "$w" log -1 --format=%s "$c")
            name=$(slug "$subj")
        fi
        name=$(printf '%04d-%s' "$i" "$name")
        # Тема и описание — как в коммите, без строки Patch: (её добавит prepare).
        {
            wgit "$w" log -1 --format=%B "$c" | sed '/^Patch: /d' | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
            echo
            wgit "$w" diff --no-color --no-ext-diff "$c^" "$c" | sed -n '/^diff --git /,$p'
        } > "$PD/$lib/$name.patch"
        echo "    $name.patch"
    done
    rmdir "$PD/$lib" 2>/dev/null || true
    # Копия теперь совпадает с набором — отметить как подготовленную.
    wgit "$w" rev-parse HEAD > "$w/.git/oneir-prepared-head"
    fingerprint "$lib" > "$w/.git/oneir-fingerprint"
    say "$lib: сохранено патчей: $i"
    [ "$i" -gt 0 ] && echo "Дальше: git add patches/$lib && git commit"
    return 0
}

status() {
    printf '%-18s %-7s %s\n' "библиотека" "патчей" "рабочая копия"
    for lib in $(libs_all); do
        local n st w=$WS/$lib
        n=$(patch_list "$lib" | grep -c . || true)
        if [ ! -d "$w/.git" ]; then st="нет"
        elif has_local_work "$w"; then st="есть несохранённые правки"
        elif [ "$(cat "$w/.git/oneir-fingerprint" 2>/dev/null)" != "$(fingerprint "$lib")" ]; then st="устарела (prepare)"
        else st="готова"; fi
        printf '%-18s %-7s %s\n' "$lib" "$n" "$st"
    done
}

cmd=${1:-}; shift || true
case "$cmd" in
    prepare) if [ $# -eq 0 ]; then set -- $(libs_all); fi
             for l in "$@"; do prepare "$l"; done
             say "готово" ;;
    save)    [ $# -eq 1 ] || die "укажите одну библиотеку: save имя"
             save "$1" ;;
    status)  status ;;
    *)       sed -n '2,30p' "$0"; exit 1 ;;
esac
