#!/usr/bin/env bash

if [ -z "${BASH_VERSION:-}" ]; then
    exec bash "$0" "$@"
fi

set -euo pipefail
command -v jq >/dev/null || { echo 'missing jq' >&2; exit 1; }

root="$(cd "$(dirname "$0")/.." && pwd)"
if (( $# )); then
    echo 'run without arguments to split the builds' >&2
    exit 1
fi

if [[ ! -s "$root/scripts/pck-loader.js" || ! -r "$root/scripts/pck-loader.js" ]]; then
    echo 'missing scripts/pck-loader.js' >&2
    exit 1
fi
declare -A packs
presets=(web web-threads)
for name in web-lite web-lite-threads; do
    if [[ -d "$root/build/$name" ]]; then presets+=("$name"); fi
done

for name in "${presets[@]}"; do
    folder="$root/build/$name"
    if [[ ! -s "$folder/index.html" ]]; then
        echo "missing build: $name; run scripts/build.sh first" >&2
        exit 1
    fi
    config="$(sed -nE 's/^[[:space:]]*const GODOT_CONFIG = (\{.*\});$/\1/p' "$folder/index.html")"
    pack="$(jq -er '.mainPack // "index.pck"' <<< "$config")"
    [[ "$pack" =~ ^index\.(pck|pcz)$ ]] || { echo "unsupported pack: $pack" >&2; exit 1; }
    packs[$name]="$pack"
    if [[ ! -s "$folder/$pack" ]]; then
        if [[ -s "$folder/$pack.part-0000" ]] && grep -q 'loadSplitPck(engine, {' "$folder/index.html"; then
            continue
        fi
        echo "missing pack: $name; run scripts/build.sh first" >&2
        exit 1
    fi
    if ! grep -Eq "src=['\"]index\.js['\"]" "$folder/index.html" ||
       ! grep -Eq '(const|var|let) engine = new Engine\(' "$folder/index.html"; then
        echo "use the default godot html page: $name" >&2
        exit 1
    fi
done

html=''
trap 'if [[ -n "$html" ]]; then rm -f -- "$html"; fi' EXIT

for name in "${presets[@]}"; do
    folder="$root/build/$name"
    pack="${packs[$name]}"
    if [[ ! -s "$folder/$pack" ]]; then
        echo "already split: $name"
        continue
    fi

    rm -f -- "$folder/$pack".part-*
    split -b 20000000 -d -a 4 "$folder/$pack" "$folder/$pack.part-"
    manifest="$(
        printf '{"file":"%s","size":%s,"parts":[' "$pack" "$(stat -c %s "$folder/$pack")"
        separator=''
        for part in "$folder/$pack".part-*; do
            hash="$(sha256sum "$part")"
            printf '%s{"file":"%s","size":%s,"sha256":"%s"}' \
                "$separator" "$(basename "$part")" "$(stat -c %s "$part")" "${hash%% *}"
            separator=','
        done
        printf ']}'
    )"

    html="$(mktemp "$folder/index.html.XXXXXX")"
    awk -v loader="$root/scripts/pck-loader.js" -v manifest="$manifest" '
        { print }
        /engine = new Engine\(/ {
            while ((getline line < loader) > 0) print line
            close(loader)
            print "loadSplitPck(engine, " manifest ");"
        }
    ' "$folder/index.html" > "$html"
    chmod --reference="$folder/index.html" "$html"
    mv -- "$html" "$folder/index.html"
    html=''
    rm -- "$folder/$pack"
    echo "split pack: $name"
done
