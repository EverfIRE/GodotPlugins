"""Run Godot tests, then install each package into its own disposable editor project."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / "tests"
PLUGINS = ["ef_ability", "ef_items", "ef_tags", "ef_world", "ef_pcg", "ef_ui"]


def godot(project, *args, marker=None):
    run = subprocess.run([engine, "--headless", "--path", str(project), *args],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         timeout=100, encoding="utf-8", errors="replace")
    log = run.stdout
    if (run.returncode or "ERROR:" in log or "WARNING:" in log or
            (marker and marker not in log)):
        raise RuntimeError(f"{args} in {project}\n{log}")
    for line in log.splitlines():
        if line.startswith(("DOCK ", "PROBE_DONE", "STORY_PLAY_READY")) or "checks" in line:
            print(line, flush=True)


def unpack(project, plugins, packages):
    for plugin in plugins:
        if packages:
            with zipfile.ZipFile(packages / (plugin + ".zip")) as archive:
                archive.extractall(project)
        else:
            shutil.copytree(ROOT / "addons" / plugin, project / "addons" / plugin)


def install(project, plugins, packages):
    unpack(project, plugins, packages)
    if "ef_ui" in plugins:
        (project / "probe_icon.svg").write_text(
            '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">'
            '<path d="M1 1H15L8 15Z" fill="white"/></svg>', encoding="utf8")
    probe = project / "addons" / "probe"
    probe.mkdir()
    shutil.copyfile(TESTS / "editor_probe.gd.txt", probe / "probe.gd")
    (probe / "plugin.cfg").write_text('[plugin]\nname="Probe"\ndescription="Test"\n'
                                      'author="EverfIRE"\nversion="1"\nscript="probe.gd"\n')
    enabled = ", ".join(f'"res://addons/{p}/plugin.cfg"' for p in [*plugins, "probe"])
    (project / "project.godot").write_text(
        f'config_version=5\n[application]\nconfig/name="EF-{project.name}"\n'
        'config/features=PackedStringArray("4.8")\n[editor_plugins]\n'
        f'enabled=PackedStringArray({enabled})\n', encoding="utf8")
    print("Testing", *plugins, flush=True)
    godot(project, "--editor", "--quit-after", "180", marker=f"PROBE_DONE {len(plugins)} failures=0")
    if "ef_ui" in plugins:
        godot(project, "--script", "res://addons/ef_ui/tests/verify_designer.gd", "--", "--probe-icon", marker="failures=0")
        for suite in ("workflow", "canvas", "appearance", "reactions", "shortcuts", "keymap",
                      "surface", "effects", "events", "input_map", "rule_transfer"):
            godot(project, "--script", f"res://addons/ef_ui/tests/verify_{suite}.gd", marker="failures=0")
        godot(project, "--script", "res://addons/ef_ui/tests/verify_canvas.gd", "--", "--portable", marker="failures=0")
    if "ef_world" in plugins:
        godot(project, "--script", "res://addons/ef_world/runtime/play.gd", "--",
              "--story-smoke", marker="STORY_PLAY_READY")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.getenv("GODOT", "godot"))
    parser.add_argument("--packages", type=Path, help="Check the actual archives instead of the working tree")
    parser.add_argument("--only", choices=[*PLUGINS, "combined", "runtime"])
    args = parser.parse_args()
    engine = args.godot
    if args.only in (None, "runtime"):
        with tempfile.TemporaryDirectory(prefix="ef-unit-") as folder:
            path = Path(folder)
            unpack(path, PLUGINS, args.packages)
            shutil.copytree(TESTS, path / "tests")
            config = (ROOT / "project.godot").read_text(encoding="utf8")
            (path / "project.godot").write_text(config.replace("EverfIRE Workshops", path.name), encoding="utf8")
            godot(path, "--import")
            for test in sorted(TESTS.glob("*.gd")):
                if test.name not in {"native_suite.gd", "benchmark.gd"}:
                    godot(path, "--script", "res://tests/" + test.name, marker="checks")
    for name in [*PLUGINS, "combined"]:
        if args.only and args.only != name:
            continue
        with tempfile.TemporaryDirectory(prefix="ef-probe-") as folder:
            install(Path(folder), PLUGINS if name == "combined" else [name], args.packages)
