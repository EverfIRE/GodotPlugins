"""Produce one reproducible, self-contained addon zip for each editor."""
import argparse
import hashlib
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "packages"
OUT.mkdir(exist_ok=True)
(OUT / ".gdignore").touch()
keys = ("ability", "items", "tags", "world", "pcg", "ui")
parser = argparse.ArgumentParser()
parser.add_argument("--only", choices=["ef_" + key for key in keys])
target = parser.parse_args().only
checksum_file = OUT / "SHA256SUMS"
checksums = []
if target and checksum_file.exists():
    checksums = [line for line in checksum_file.read_text("ascii").splitlines(True)
                 if not line.strip().endswith("  " + target + ".zip")]
for key in keys:
    if target and "ef_" + key != target:
        continue
    name = "ef_" + key
    base = ROOT / "addons" / name
    for path in ("LICENSE", "plugin.cfg", "plugin.gd", "README.md", name + ".gdextension",
                 "native/godot-cpp-LICENSE.txt", "native/CMakeLists.txt", f"bin/{name}.dll",
                 f"bin/lib{name}.arm64-v8a.so", f"bin/lib{name}.x86_64.so"):
        if not (base / path).is_file():
            raise FileNotFoundError(base / path)
    dest = OUT / (name + ".zip")
    with ZipFile(dest, "w") as archive:
        for path in sorted(base.rglob("*")):
            if not path.is_file() or path.match("~*.dll"):
                continue
            if path.suffix not in {".cpp", ".hpp", ".cfg", ".gd", ".uid", ".gdextension",
                                   ".so", ".dll", ".gdshader", ".gdshaderinc", ".tres", ".json", ".txt", ".md"} and path.name not in {"LICENSE", ".gdignore"}:
                raise ValueError(f"Unexpected file in package: {path}")
            info = ZipInfo(path.relative_to(ROOT).as_posix())
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, path.read_bytes(), compress_type=ZIP_DEFLATED, compresslevel=9)
    checksum = hashlib.sha256(dest.read_bytes()).hexdigest()
    checksums.append(f"{checksum}  {dest.name}\n")
    print(dest.name, dest.stat().st_size, checksum)
(OUT / "SHA256SUMS").write_bytes("".join(checksums).encode("ascii"))
