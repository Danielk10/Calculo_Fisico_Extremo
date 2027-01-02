#!/usr/bin/env python3
"""Empaqueta Python 3.11 + NumPy + MED + Gmsh/OCCT + TFEL/MGIS + Code_Aster 17.6.0
para Android (APK separado por ABI), cumpliendo estrictamente:
- Cero ejecutables o .so en assets/ (todo en jniLibs/<abi>/lib*.so para W^X Android 10-16+).
- Extensiones C de Python (numpy/med) aplanadas como libpyext_<mod>.so en jniLibs/<abi>/
  y cargadas vía sitecustomize.py desde ANDROID_NATIVE_LIB_DIR.
- Verificación ELF completa por ABI (e_machine exacto, 16 KiB en todos los ELF compilados,
  SONAME/NEEDED sin versión, sin RPATH/RUNPATH/TEXTREL, sin libomp/_ZGV, grafo de
  dependencias cerrado dentro de jniLibs/<abi>/ + bibliotecas del sistema Android).
"""
import ast
import gzip
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import zipfile
from pathlib import Path
from tempfile import TemporaryDirectory

MACHINES = {
    "arm64-v8a": (2, 183),
    "armeabi-v7a": (1, 40),
    "x86_64": (2, 62),
    "x86": (1, 3),
    "riscv64": (2, 243),
}
ROOT = Path(os.environ.get("CAE_BUILD_ROOT", f"/tmp/cae-android-{os.getuid()}"))
SDK = Path(os.environ.get("ANDROID_SDK_ROOT", "/tmp/android-sdk"))
NDK = Path(os.environ.get("ANDROID_NDK_HOME", SDK / "ndk/30.0.16248370"))
BIN = NDK / "toolchains/llvm/prebuilt/linux-x86_64/bin"
SYSTEM_LIBS = {
    "libc.so", "libm.so", "libz.so", "liblog.so", "libdl.so", "libandroid.so",
    "libEGL.so", "libGLESv2.so", "libGLESv3.so",
}

SITECUSTOMIZE_PY = r'''"""Bootstrap de extensiones nativas Android desde nativeLibraryDir (W^X)."""
import importlib.abc
import importlib.machinery
import importlib.util
import os
import sys


class _AndroidNativeExtFinder(importlib.abc.MetaPathFinder):
    _ASTER_ALIASES = {"libaster", "aster", "aster_core", "aster_fonctions"}

    def __init__(self, lib_dir):
        self.lib_dir = lib_dir

    def find_spec(self, fullname, path=None, target=None):
        if fullname in self._ASTER_ALIASES:
            so = os.path.join(self.lib_dir, "libaster.so")
            if os.path.isfile(so):
                loader = importlib.machinery.ExtensionFileLoader(fullname, so)
                return importlib.util.spec_from_loader(fullname, loader, origin=so)
            return None
        flat = "libpyext_" + fullname.replace(".", "__") + ".so"
        so = os.path.join(self.lib_dir, flat)
        if os.path.isfile(so):
            loader = importlib.machinery.ExtensionFileLoader(fullname, so)
            return importlib.util.spec_from_loader(fullname, loader, origin=so)
        return None


_lib_dir = os.environ.get("ANDROID_NATIVE_LIB_DIR")
if _lib_dir and os.path.isdir(_lib_dir):
    sys.meta_path.insert(0, _AndroidNativeExtFinder(_lib_dir))
'''


def is_elf(path: Path) -> bool:
    try:
        with path.open("rb") as f:
            return f.read(4) == b"\x7fELF"
    except OSError:
        return False


def strip_copy(src: Path, dst: Path, executable: bool = False, strip: bool = True):
    if strip:
        subprocess.run(
            [str(BIN / "llvm-strip"), "--strip-unneeded", "-o", str(dst), str(src)],
            check=True,
        )
    else:
        shutil.copy2(src, dst)
    dst.chmod(0o755 if executable else 0o644)


def check_elf(file: Path, abi: str, available_libs: set, executable: bool = False):
    with file.open("rb") as f:
        header = f.read(20)
    if (
        header[:4] != b"\x7fELF"
        or header[5] != 1
        or (header[4], struct.unpack_from("<H", header, 18)[0]) != MACHINES[abi]
        or struct.unpack_from("<H", header, 16)[0] != 3
    ):
        raise ValueError(f"{file} no es un ELF PIE/DSO válido de {abi}")

    report = subprocess.check_output([str(BIN / "llvm-readelf"), "-ldW", str(file)], text=True)
    loads = [
        int(line.split()[-1], 16)
        for line in report.splitlines()
        if line.strip().startswith("LOAD ")
    ]
    if not loads:
        raise ValueError(f"Sin segmentos LOAD en {file}")
    # NDK r30 precompilado entrega libc++_shared.so en 4 KiB para 32 bits y riscv64;
    # todos nuestros ELF compilados exigen >= 16 KiB en las 5 ABI.
    allow_4k = file.name == "libc++_shared.so" and abi in {"armeabi-v7a", "x86", "riscv64"}
    if not allow_4k and min(loads) < 16384:
        raise ValueError(f"Falta alineación 16 KiB ({hex(min(loads))}) en {file}")

    if re.search(r"\((?:RPATH|RUNPATH|TEXTREL)\)", report):
        raise ValueError(f"{file} contiene RPATH, RUNPATH o TEXTREL")
    if executable != ("INTERP" in report):
        raise ValueError(f"Tipo ejecutable/librería inesperado en {file}")

    soname_m = re.search(r"Library soname:\s*\[(.*?)\]", report)
    if soname_m and re.search(r"\.so\.[0-9]", soname_m.group(1)):
        raise ValueError(f"SONAME versionado ({soname_m.group(1)}) en {file}")

    needs = set(re.findall(r"\(NEEDED\).*?\[(.*?)\]", report))
    for dep in needs:
        if re.search(r"\.so\.[0-9]", dep) or dep in {
            "libomp.so",
            "libstdc++.so",
            "libgcc_s.so",
            "libc.so.6",
            "libtk8.6.so",
            "libX11.so",
            "libxcb.so",
            "libXft.so",
            "libfontconfig.so",
        }:
            raise ValueError(f"Dependencia prohibida {dep} en {file}")
    missing = needs - SYSTEM_LIBS - available_libs
    if missing:
        raise ValueError(f"{file} requiere bibliotecas ausentes en jniLibs/{abi}: {sorted(missing)}")

    nm_out = subprocess.check_output(
        [str(BIN / "llvm-nm"), "-D", "--undefined-only", str(file)],
        text=True,
        stderr=subprocess.DEVNULL,
    )
    if re.search(r"\bU _ZGV", nm_out):
        raise ValueError(f"{file} referencia símbolos glibc libmvec (_ZGV*)")


def resolve_aster_libdir(prefix: Path) -> Path:
    for cand in (prefix / "lib/aster", prefix / "lib64/aster"):
        if cand.is_dir() and (cand / "libaster.so").is_file():
            return cand.resolve()
    raise FileNotFoundError(f"No se encontró libaster.so en {prefix}")


def sanitize_text(text: str) -> str:
    return text.replace(str(ROOT), "/usr").replace(str(NDK), "/ndk")


def add_stdlib(dest_assets: Path):
    lib = ROOT / "src/python/Lib"
    if not (lib / "encodings/utf_8.py").is_file():
        lib = ROOT / "host/py311/lib/python3.11"
    if not (lib / "encodings/utf_8.py").is_file():
        raise FileNotFoundError(f"Falta la biblioteca estándar de CPython en {lib}")
    skip = {"test", "tests", "idlelib", "turtledemo", "ensurepip", "tkinter", "__pycache__", "site-packages", "lib-dynload"}
    with zipfile.ZipFile(dest_assets / "python311.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=6) as out:
        for path in sorted(lib.rglob("*.py")):
            rel = path.relative_to(lib)
            if skip.intersection(rel.parts):
                continue
            out.writestr(zipfile.ZipInfo(rel.as_posix()), path.read_bytes(), zipfile.ZIP_DEFLATED)
        out.writestr(zipfile.ZipInfo("sitecustomize.py"), SITECUSTOMIZE_PY.encode("utf-8"), zipfile.ZIP_DEFLATED)


def add_aster_data(dest_assets: Path, ref_abi: str):
    """Empaqueta elem.1, share/aster y los .py puros de site-packages (numpy, med,
    code_aster, run_aster) en aster_data.zip para extraerlos al sistema de archivos
    privado (code_aster/Behaviours escanea su directorio con os.listdir/glob)."""
    prefix = ROOT / "prefix" / ref_abi
    sp = prefix / "lib/python3.11/site-packages"
    aster_lib = resolve_aster_libdir(prefix)
    elem1 = aster_lib / "elem.1"
    if not elem1.is_file():
        raise FileNotFoundError(f"Falta {elem1}")
    share_dir = prefix / "share/aster"
    skip_dirs = {"__pycache__", "tests", "testing", "doc", "docs", "f2py", "distutils", "benchmarks"}
    with zipfile.ZipFile(dest_assets / "aster_data.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=6) as out:
        out.write(elem1, arcname="lib/elem.1")
        # NumPy y MED (.py puros)
        for pkg in ("numpy", "med"):
            pkg_dir = sp / pkg
            if not pkg_dir.is_dir():
                raise FileNotFoundError(f"Falta paquete Python {pkg_dir}")
            for path in sorted(pkg_dir.rglob("*.py")):
                rel = path.relative_to(sp)
                if skip_dirs.intersection(rel.parts):
                    continue
                data = path.read_bytes()
                if path.name == "__config__.py":
                    data = sanitize_text(data.decode("utf-8", errors="ignore")).encode("utf-8")
                out.writestr(zipfile.ZipInfo(f"site-packages/{rel.as_posix()}"), data, zipfile.ZIP_DEFLATED)
        # Code_Aster y run_aster (.py puros)
        for pkg in ("code_aster", "run_aster"):
            pkg_dir = aster_lib / pkg
            if not pkg_dir.is_dir():
                continue
            for path in sorted(pkg_dir.rglob("*.py")):
                rel = path.relative_to(aster_lib)
                if "__pycache__" in rel.parts:
                    continue
                if rel.as_posix() == "code_aster/Utilities/aster_config.py":
                    raw = sanitize_text(path.read_text(encoding="utf-8", errors="ignore"))
                    raw = re.sub(
                        r"ASTER_HAVE_64_BITS\s*=\s*1,?",
                        "ASTER_HAVE_64_BITS=(1 if __import__('struct').calcsize('P') == 8 else 0),",
                        raw,
                    )
                    raw = re.sub(
                        r"ASTER_PLATFORM_LINUX64\s*=\s*1,?",
                        "ASTER_PLATFORM_LINUX64=(1 if __import__('struct').calcsize('P') == 8 else 0),",
                        raw,
                    )
                    raw = re.sub(
                        r"PYTHONDIR\s*=\s*r?\"[^\"]*\"",
                        'PYTHONDIR=r"/usr/lib/python3.11/site-packages"',
                        raw,
                    )
                    raw = re.sub(
                        r"PYTHONARCHDIR\s*=\s*r?\"[^\"]*\"",
                        'PYTHONARCHDIR=r"/usr/lib/python3.11/site-packages"',
                        raw,
                    )
                    out.writestr(
                        zipfile.ZipInfo(f"site-packages/{rel.as_posix()}"),
                        raw.encode("utf-8"),
                        zipfile.ZIP_DEFLATED,
                    )
                else:
                    out.writestr(
                        zipfile.ZipInfo(f"site-packages/{rel.as_posix()}"),
                        path.read_bytes(),
                        zipfile.ZIP_DEFLATED,
                    )
        # Tcl 8.6 (init.tcl), OCCT DrawResources (DrawPlugin) y gmsh.py para DRAWEXE -b / import gmsh
        tcl_dir = prefix / "lib/tcl8.6"
        if (tcl_dir / "init.tcl").is_file():
            for path in sorted(tcl_dir.rglob("*")):
                if path.is_symlink() or not path.is_file() or is_elf(path):
                    continue
                rel = path.relative_to(tcl_dir)
                if "tzdata" in rel.parts or "msgs" in rel.parts:
                    continue
                out.write(path, arcname=f"lib/tcl8.6/{rel.as_posix()}")
        for draw_res in (
            prefix / "share/opencascade/resources/DrawResources",
            prefix / "share/opencascade/src/DrawResources",
            prefix / "src/DrawResources",
        ):
            if (draw_res / "DrawPlugin").is_file():
                for path in sorted(draw_res.rglob("*")):
                    if path.is_symlink() or not path.is_file() or is_elf(path):
                        continue
                    rel = path.relative_to(draw_res)
                    out.write(path, arcname=f"share/opencascade/resources/DrawResources/{rel.as_posix()}")
                break
        # Datos VTK libproj (proj.db portable) si están presentes en el prefijo
        vtk_proj = prefix / "share/vtk-9.7/proj"
        if vtk_proj.is_dir():
            for path in sorted(vtk_proj.rglob("*")):
                if path.is_symlink() or not path.is_file() or is_elf(path):
                    continue
                rel = path.relative_to(vtk_proj)
                out.write(path, arcname=f"share/vtk-9.7/proj/{rel.as_posix()}")
        gmsh_py = sp / "gmsh.py"
        if not gmsh_py.is_file():
            gmsh_py = prefix / "lib/gmsh.py"
        if gmsh_py.is_file():
            out.writestr(zipfile.ZipInfo("site-packages/gmsh.py"), gmsh_py.read_bytes(), zipfile.ZIP_DEFLATED)
        if share_dir.is_dir():
            for path in sorted(share_dir.rglob("*")):
                if path.is_symlink() or not path.is_file():
                    continue
                if path.name in {"CTestTestfile.cmake", "create_install_script", "post_install", "ddt_wrapper.tmpl"}:
                    continue
                rel = path.relative_to(share_dir)
                if path.name == "config.json":
                    cfg = json.loads(path.read_text(encoding="utf-8"))
                    cfg["FC"] = ""
                    cfg["FCFLAGS"] = []
                    cfg["exectool"] = {}
                    cfg["tmpdir"] = "."
                    cfg["shared_tmpdir"] = "."
                    out.writestr(
                        zipfile.ZipInfo(f"share/aster/{rel.as_posix()}"),
                        json.dumps(cfg, indent=2).encode("utf-8"),
                        zipfile.ZIP_DEFLATED,
                    )
                elif path.suffix in {".json", ".txt", ".sh", ".per"}:
                    txt = sanitize_text(path.read_text(encoding="utf-8", errors="ignore"))
                    out.writestr(
                        zipfile.ZipInfo(f"share/aster/{rel.as_posix()}"),
                        txt.encode("utf-8"),
                        zipfile.ZIP_DEFLATED,
                    )
                else:
                    out.write(path, arcname=f"share/aster/{rel.as_posix()}")


def stage_abi(dest: Path, abi: str):
    prefix = ROOT / "prefix" / abi
    aster_lib = resolve_aster_libdir(prefix)
    native = dest / "jniLibs" / abi
    native.mkdir(parents=True)

    # 1. Ejecutables -> lib*_bin.so
    exec_map = [
        (prefix / "bin/python3.11", "libpython_bin.so"),
        (prefix / "bin/gmsh", "libgmsh_bin.so"),
        (prefix / "bin/mdump" if (prefix / "bin/mdump").is_file() else prefix / "bin/mdump4", "libmdump_bin.so"),
        (prefix / "bin/mfront", "libmfront_bin.so"),
        (prefix / "bin/DRAWEXE", "libDRAWEXE_bin.so"),
        (prefix / "bin/tclsh8.6", "libtclsh_bin.so"),
    ]
    executables = set()
    for src, name in exec_map:
        if not src.is_file():
            raise FileNotFoundError(f"Falta ejecutable {src} en {abi}")
        strip_copy(src, native / name, executable=True, strip=True)
        executables.add(name)

    # 2. Bibliotecas compartidas de lib/ y lib/aster/ (excluyendo overlays ajenos y OpenSees)
    for libdir in (prefix / "lib", aster_lib):
        for path in sorted(libdir.iterdir()):
            if path.is_symlink() or not path.is_file() or path.suffix != ".so":
                continue
            low = path.name.lower()
            if "opensees" in low or low.startswith(("libspooles", "libarpack")):
                continue
            if not is_elf(path):
                continue
            dst = native / path.name
            if dst.exists():
                continue
            strip_copy(path, dst, executable=False, strip=(path.name != "libc++_shared.so"))

    # 3. Extensiones C de Python (numpy y med) -> libpyext_<mod>.so
    sp = prefix / "lib/python3.11/site-packages"
    pyext_count = 0
    for pkg in ("numpy", "med"):
        pkg_dir = sp / pkg
        for path in sorted(pkg_dir.rglob("*.so")):
            if path.is_symlink() or not path.is_file():
                continue
            rel = path.relative_to(sp).as_posix()
            # Quitar sufijo .cpython-311.so o .so
            mod_path = re.sub(r"(\.cpython-[0-9]+)?\.so$", "", rel)
            fullname = mod_path.replace("/", ".")
            flat_name = "libpyext_" + fullname.replace(".", "__") + ".so"
            strip_copy(path, native / flat_name, executable=False, strip=True)
            pyext_count += 1

    # 4. Auditoría ELF completa con verificación de grafo cerrado de dependencias
    all_files = sorted(native.iterdir())
    available = {f.name for f in all_files}
    for f in all_files:
        check_elf(f, abi, available, executable=(f.name in executables))

    # 5. _sysconfigdata por ABI sanitizado
    assets = dest / "assets/aster"
    config, = (prefix / "lib").glob("_sysconfigdata_*.py")
    data = ast.literal_eval(ast.parse(config.read_text()).body[0].value)
    for key, value in data.items():
        if isinstance(value, str):
            data[key] = sanitize_text(value)
    with zipfile.ZipFile(assets / f"sysconfig_{abi}.zip", "w", zipfile.ZIP_DEFLATED) as out:
        out.writestr(
            zipfile.ZipInfo(config.name),
            "build_time_vars = " + repr(data),
            zipfile.ZIP_DEFLATED,
        )

    total_mb = sum(f.stat().st_size for f in all_files) / (1024 * 1024)
    print(f"{abi}: {len(all_files)} ELF verificados ({pyext_count} pyext, {total_mb:.1f} MiB sin comprimir) OK")


def stage(dest: Path, abis: list[str]):
    assets = dest / "assets/aster"
    assets.mkdir(parents=True)
    add_stdlib(assets)
    add_aster_data(assets, abis[0])
    for abi in abis:
        stage_abi(dest, abi)
    assets_mb = sum(f.stat().st_size for f in assets.iterdir()) / (1024 * 1024)
    print(f"assets/aster: {assets_mb:.1f} MiB totales ({', '.join(sorted(f.name for f in assets.iterdir()))})")


def main():
    if len(sys.argv) < 3:
        raise SystemExit("Uso: package-aster.py <dest/runtime> <abi> [abi...]")
    dest = Path(sys.argv[1]).absolute()
    abis = sys.argv[2:]
    if not abis or not set(abis) <= MACHINES.keys() or len(abis) != len(set(abis)):
        raise ValueError("Indica una o más ABI Android válidas sin repetir")
    if dest.name != "runtime" or dest.is_symlink():
        raise ValueError("El directorio de salida debe llamarse runtime")
    dest.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=dest.parent) as temp:
        new = Path(temp) / "runtime"
        stage(new, abis)
        if dest.exists():
            if not (dest / ".generated").is_file():
                raise ValueError(f"{dest} no fue generado por esta herramienta")
            shutil.rmtree(dest)
        (new / ".generated").touch()
        new.rename(dest)


if __name__ == "__main__":
    main()
