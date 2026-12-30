#!/usr/bin/env bash

if [ -z "${BASH_VERSION:-}" ]; then
    exec bash "$0" "$@"
fi

set -euo pipefail
shopt -s nullglob

root="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$root/.tools/bin:$PATH"
source "$root/scripts/paths.sh"
small=false
presets=(web web-threads web-lite web-lite-threads)
if (( $# )); then
    if [[ $# != 1 || "$1" != --small ]]; then
        echo 'usage: scripts/build.sh [--small]' >&2
        exit 1
    fi
    small=true
    presets=(web-lite web-lite-threads)
fi

if [[ ! -f "$root/work/project/project.godot" ]]; then
    echo 'missing work/project; run scripts/recover.sh first' >&2
    exit 1
fi

ask_path godot 'godot executable' "$(command -v godot || true)"
command -v "$godot" >/dev/null || { echo 'godot executable not found' >&2; exit 1; }
case "$("$godot" --version)" in
    3.6.*)
        export_args=(--export)
        pack_args=(--export-pack)
        errors='^SCRIPT ERROR:'
        command -v woff2_compress >/dev/null || { echo 'missing woff2_compress' >&2; exit 1; }
        for file in web_nothreads_release.zip web_release.zip; do
            [[ -s "$root/.tools/templates/$file" ]] || { echo 'run scripts/build-tools.sh first' >&2; exit 1; }
        done
        ;;
    4.[3-9].*|4.[1-9][0-9].*)
        export_args=(--headless --rendering-method gl_compatibility --export-release)
        pack_args=(--headless --rendering-method gl_compatibility --export-pack)
        errors='^SCRIPT ERROR:|^ERROR:'
        ;;
    *)
        echo 'use godot 3.6.x or 4.3+ with web export templates' >&2
        exit 1
        ;;
esac
for tool in rsync jq unzip; do
    command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
if $small; then
    [[ "${export_args[0]}" == --export ]] || { echo 'small build needs godot 3.6.x' >&2; exit 1; }
    command -v hb-subset >/dev/null || { echo 'missing hb-subset' >&2; exit 1; }
    command -v zip >/dev/null || { echo 'missing zip' >&2; exit 1; }
fi

project="$(mktemp -d "$root/work/export.XXXXXX")"
lite_project=''
trap 'rm -rf -- "$project"; if [[ -n "$lite_project" ]]; then rm -rf -- "$lite_project"; fi' EXIT
rsync -a --exclude .git "$root/work/project/" "$project/"
if $small; then
    git -C "$project" apply "$root/patches/small/0001-no-cjk.patch"
    texture_sizes="$project/.texture-sizes"
    : > "$texture_sizes"
fi

if [[ "${export_args[0]}" == --export ]]; then
    for font in "$project/resources/fonts/raw/"*.otf "$project/resources/fonts/raw/"*.ttf; do
        name="$(basename "$font")"
        if $small && [[ "$name" == NotoSans* ]]; then
            hb-subset "$font" --unicodes='*' --unicodes-=1100-11FF,2E80-2FFF,3040-318F,31A0-31BF,31F0-9FFF,A960-A97F,AC00-D7FF,F900-FAFF,FF65-FF9F,16FE0-18DFF,1AFF0-1B2FF,20000-323AF \
                --name-legacy --notdef-outline --glyph-names --output-file="$font.subset"
            mv -- "$font.subset" "$font"
        fi
        woff2_compress "$font"
        printf '[remap]\npath="res://resources/fonts/raw/%s.woff2"\n' "${name%.*}" > "$font.remap"
        rm -- "$font"
    done
    sed -i 's#mods-unpacked/\*\*"#mods-unpacked/**,*.remap"#' "$project/export_presets.cfg"
    while IFS= read -r -d '' texture; do
        quality=0.5
        if ! $small; then
            case "${texture,,}" in
                */title_screen/*|*/title_screen_*|*background*.png.import|*/bg_mono.png.import|*/bg_color.png.import) ;;
                *) continue ;;
            esac
            case "${texture##*/}" in *logo*|*text*) continue ;; esac
            grep -q '^flags/filter=true$' "$texture" || continue
            quality=0.95
        fi
        sed -i -e 's#^compress/mode=.*#compress/mode=1#' -e "s#^compress/lossy_quality=.*#compress/lossy_quality=$quality#" "$texture"
        if $small; then
            case "${texture,,}" in
                *chinese*) ;;
                */items/*|*/weapons/*|*/characters/*|*/units/player/*|*logo*) continue ;;
            esac
            path="$(sed -n 's#^path="res://\([^"]*\.stex\)"$#\1#p' "$texture")"
            [[ -n "$path" ]] || continue
            [[ "$path" =~ ^\.import/[^/]+\.stex$ ]] || { echo "bad texture path: $path" >&2; exit 1; }
            read -r width height < <(od -An --endian=big -tu4 -j16 -N8 "${texture%.import}")
            if (( width < 64 || height < 64 )); then continue; fi
            if (( width > 65535 || height > 65535 )); then
                echo "texture too large: $texture" >&2
                exit 1
            fi
            limit=$(( (width > height ? width : height) / 2 ))
            if [[ "${texture,,}" == *chinese* ]]; then limit=16; fi
            sed -i "s/^size_limit=.*/size_limit=$limit/" "$texture"
            printf '%s\0%s\0' "${texture%.import}" "$path" >> "$texture_sizes"
        fi
    done < <(find "$project" -type f -iname '*.png.import' -print0)
    find "$project/.import" -type f -name '*.md5' -delete
fi

for preset in "${presets[@]}"; do
    export_project="$project"
    case "$preset" in
        web-lite*)
            if [[ -z "$lite_project" ]]; then
                lite_project="$(mktemp -d "$root/work/lite.XXXXXX")"
                rsync -a "$project/" "$lite_project/"
                find "$lite_project" -type f \( -name '*.gd' -o -name '*.tscn' -o -name '*.tres' \) -exec \
                    sed -E -i 's#res://[^"\r\n]+\.(wav|mp3|ogg)#res://lite_silence.tres#g' {} +
                find "$lite_project" -type f \( -name '*.wav' -o -name '*.mp3' -o -name '*.ogg' -o \
                    -name '*.wav.import' -o -name '*.mp3.import' -o -name '*.ogg.import' -o \
                    -name '*.sample' -o -name '*.mp3str' -o -name '*.oggstr' \) -delete
            fi
            export_project="$lite_project"
            ;;
    esac
    name="$preset"
    if $small; then name="${preset/web-lite/web-very-lite}"; fi
    output="$root/build/$name"
    log="$root/work/$name.log"
    rm -rf -- "$output"
    mkdir -p "$output"

    "$godot" --path "$export_project" "${export_args[@]}" "$preset" "$output/index.html" 2>&1 | tee "$log"
    if $small; then
        while IFS= read -r -d '' image && IFS= read -r -d '' texture; do
            file="$export_project/$texture"
            [[ "$(head -c 4 "$file")" == GDST ]] || { echo "bad texture: $file" >&2; exit 1; }
            dd if="$image" bs=1 skip=18 count=2 conv=swab status=none |
                dd of="$file" bs=1 seek=6 count=2 conv=notrunc status=none
            dd if="$image" bs=1 skip=22 count=2 conv=swab status=none |
                dd of="$file" bs=1 seek=10 count=2 conv=notrunc status=none
            hash="$(md5sum < "$file")"
            sed -i "s/^dest_md5=.*/dest_md5=\"${hash%% *}\"/" "${file%.stex}.md5"
        done < "$texture_sizes"
    fi
    "$godot" --path "$export_project" "${pack_args[@]}" "$preset" "$output/index.zip" 2>&1 | tee -a "$log"
    if grep -E "$errors" "$log" | grep -vE '^ERROR: ([0-9]+ (resources still in use|RID allocations)|Pages in use exist)'; then
        echo "export failed; see $log" >&2
        exit 1
    fi
    for file in index.html index.zip index.wasm; do
        [[ -s "$output/$file" ]] || { echo "missing export: $output/$file" >&2; exit 1; }
    done
    unzip -tq "$output/index.zip"
    size="$(stat -c %s "$output/index.zip")"
    mv -- "$output/index.zip" "$output/index.pcz"
    config="$(sed -nE 's/^[[:space:]]*const GODOT_CONFIG = (\{.*\});$/\1/p' "$output/index.html")"
    config="$(jq -ec --argjson size "$size" '.mainPack="index.pcz" | .fileSizes["index.pcz"]=$size | del(.fileSizes["index.pck"])' <<< "$config")"
    awk -v config="$config" '/^[[:space:]]*const GODOT_CONFIG = / {$0="const GODOT_CONFIG = " config ";"} {print}' "$output/index.html" > "$output/new.html"
    mv -- "$output/new.html" "$output/index.html"
    rm -- "$output/index.pck"
    echo "exported $output"
done

if $small; then
    bash "$root/scripts/single-file.sh" web-very-lite
    if (( $(stat -c %s "$root/build/web-very-lite.html") >= 20000000 )); then
        echo 'very lite html must be below 20000000 bytes' >&2
        exit 1
    fi
    rm -f -- "$root/build/web-very-lite-threads.zip"
    (cd "$root/build" && zip -qr web-very-lite-threads.zip web-very-lite-threads)
    echo "made $root/build/web-very-lite-threads.zip"
else
    bash "$root/scripts/single-file.sh"
fi
