#!/usr/bin/env bash

if [ -z "${BASH_VERSION:-}" ]; then
    exec bash "$0" "$@"
fi

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tools="$root/.tools"
for tool in curl tar git python3; do
    command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
mkdir -p "$tools/templates"

if [[ ! -d "$tools/godot-3.6.1-stable" ]]; then
    curl -fL --retry 2 -o "$tools/godot.tar.gz" https://github.com/godotengine/godot/archive/refs/tags/3.6.1-stable.tar.gz
    tar -xzf "$tools/godot.tar.gz" -C "$tools"
fi
if [[ ! -d "$tools/emsdk" ]]; then
    git clone --depth 1 https://github.com/emscripten-core/emsdk.git "$tools/emsdk"
fi
"$tools/emsdk/emsdk" install 3.1.39
"$tools/emsdk/emsdk" activate 3.1.39 --embedded
source "$tools/emsdk/emsdk_env.sh"
export BINARYEN_CORES=4

if [[ ! -x "$tools/build-env/bin/scons" ]]; then
    python3 -m venv "$tools/build-env"
    "$tools/build-env/bin/pip" install scons==4.10.1
fi

flags=(platform=javascript target=release tools=no disable_3d=yes lto=full debug_symbols=no
    module_bullet_enabled=no module_csg_enabled=no module_fbx_enabled=no module_gltf_enabled=no
    module_gridmap_enabled=no module_lightmapper_cpu_enabled=no module_raycast_enabled=no
    module_vhacd_enabled=no module_xatlas_unwrap_enabled=no module_mobile_vr_enabled=no
    module_webxr_enabled=no module_webm_enabled=no module_theora_enabled=no
    module_visual_script_enabled=no module_gdnative_enabled=no module_mono_enabled=no)

for threads in no yes; do
    "$tools/build-env/bin/scons" -C "$tools/godot-3.6.1-stable" -j 8 "${flags[@]}" "threads_enabled=$threads"
    suffix=''
    output=web_nothreads_release.zip
    if [[ "$threads" == yes ]]; then suffix=.threads; output=web_release.zip; fi
    cp -- "$tools/godot-3.6.1-stable/bin/godot.javascript.opt$suffix.zip" "$tools/templates/$output.new"
    mv -- "$tools/templates/$output.new" "$tools/templates/$output"
done
