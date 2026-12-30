## brotato web port

![](screenshot.png)

see [godot web port template](https://github.com/degloved-net/godot-web-port-template) for how to build

run `sh scripts/build-tools.sh` once for the smaller engine. builds use bash, godot, `woff2_compress`, `jq` and `unzip`. `hb-subset` is also needed for the very lite build.

on debian/ubuntu: `sudo apt install woff2 libharfbuzz-bin jq unzip zip`

`sh scripts/build.sh --small` makes `build/web-very-lite.html`. characters, weapons, items and logos keep their full resolution; other textures are smaller. chinese, japanese and korean are removed.

## mods

point the script to your mod zip, then rebuild

```bash
sh scripts/add-mod.sh
sh scripts/build.sh
```

 
_some mods may need changes for the web or your game version_

