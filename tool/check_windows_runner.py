"""Cross-compile the Windows runner objects on a Unix host with MinGW-w64.

This smoke check intentionally does not link or execute a Windows application.
Run flutter pub get first. The Flutter SDK must include engine sources.
"""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import unquote, urlparse


ROOT = Path(__file__).resolve().parents[1]
WINDOWS = ROOT / "windows"


def main():
    config = json.loads((ROOT / ".dart_tool/package_config.json").read_text())
    flutter = Path(unquote(urlparse(config["flutterRoot"]).path))
    platform = flutter / "engine/src/flutter/shell/platform"
    if not any(p["name"] == "openmeister40" and p["rootUri"] == "../" for p in config["packages"]):
        raise SystemExit("Regenerate local dependencies before checking the runner.")
    includes = [WINDOWS]
    for name in ("common", "windows"):
        wrapper = platform / name / "client_wrapper/include"
        includes.extend([platform / name / "public", wrapper, wrapper / "flutter"])

    metadata = json.loads((ROOT / ".flutter-plugins-dependencies").read_text())
    plugins = {
        plugin["name"]: Path(plugin["path"]) / "windows"
        for plugin in metadata["plugins"]["windows"]
        if plugin["native_build"]
    }
    includes.extend(path / "include" for path in plugins.values())
    sources = sorted((WINDOWS / "runner").glob("*.cpp"))
    sources.append(WINDOWS / "flutter/generated_plugin_registrant.cc")
    midi = plugins.get("flutter_midi_command_windows")
    if midi is not None:
        sources.append(midi / "flutter_midi_command_windows_plugin.cpp")

    compiler = "x86_64-w64-mingw32-g++"
    with TemporaryDirectory() as directory:
        output = Path(directory)
        def compile_source(source):
            print("Compiling", source.name, flush=True)
            flags = ["-std=c++17", "-DUNICODE", "-D_UNICODE", "-DNOMINMAX"]
            if source.parent == midi:
                flags.append("-DFLUTTER_PLUGIN_IMPL")
            flags.extend(f"-I{path}" for path in includes)
            obj = output / (source.name + ".o")
            subprocess.run([compiler, *flags, "-c", source, "-o", obj], check=True)

        with ThreadPoolExecutor(max_workers=4) as pool:
            list(pool.map(compile_source, sources))

        subprocess.run(
            ["x86_64-w64-mingw32-windres", "-i", "Runner.rc", "-o", output / "Runner.res"],
            cwd=WINDOWS / "runner",
            check=True,
        )
    print("Windows object and resource checks passed. Native build still required.")


if __name__ == "__main__":
    main()
