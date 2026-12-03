#!/usr/bin/env python3
"""
Repacks a rootful (iphoneos-arm) iOS .deb into a rootless (iphoneos-arm64) .deb
for Dopamine / ElleKit:
  - Moves payload into var/jb/
  - Updates DEBIAN/control Architecture to iphoneos-arm64
  - Replaces binary Mach-O postinst/postrm scripts with safe rootless shell scripts
  - Rewrites non-system Mach-O LC_ID_DYLIB / LC_LOAD_DYLIB paths to /var/jb or @rpath
  - Re-signs patched Mach-O binaries with ldid -S
"""

import os
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

MACHO_MAGICS = {
    b"\xca\xfe\xba\xbe",  # FAT_MAGIC
    b"\xbe\xba\xfe\xca",  # FAT_CIGAM
    b"\xcf\xfa\xed\xfe",  # MH_MAGIC_64
    b"\xce\xfa\xed\xfe",  # MH_MAGIC
}

SYSTEM_PREFIXES = (
    "/System/Library/",
    "/usr/lib/libSystem",
    "/usr/lib/libobjc",
    "/usr/lib/libc++",
    "/usr/lib/libz",
    "/usr/lib/libsqlite3",
    "/usr/lib/libxml2",
    "/usr/lib/libiconv",
    "/usr/lib/system/",
    "/usr/lib/swift/",
    "@rpath/",
    "@loader_path/",
    "@executable_path/",
    "/var/jb/",
)

ROOTLESS_POST_SCRIPT = """#!/bin/sh
killall -9 AppStore appstored itunesstored 2>/dev/null || true
exit 0
"""


def find_tool(names: list[str]) -> str:
    search_dirs = []
    theos = os.environ.get("THEOS") or str(Path.home() / "theos")
    for rel in (
        "toolchain/linux/iphone/bin",
        "toolchain/linux/iphone/usr/bin",
        "bin",
    ):
        d = Path(theos) / rel
        if d.is_dir():
            search_dirs.append(str(d))

    for name in names:
        for d in search_dirs:
            candidate = Path(d) / name
            if candidate.is_file() and os.access(candidate, os.X_OK):
                return str(candidate)
        found = shutil.which(name)
        if found:
            return found

    raise RuntimeError(f"Required tool not found: {names}")


def is_macho(path: Path) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    try:
        with path.open("rb") as f:
            return f.read(4) in MACHO_MAGICS
    except OSError:
        return False


def parse_macho_commands(path: Path) -> tuple[set[str], set[str], set[str]]:
    """Returns (id_dylibs, load_dylibs, rpaths) across all Mach-O slices."""
    buf = path.read_bytes()
    id_dylibs: set[str] = set()
    load_dylibs: set[str] = set()
    rpaths: set[str] = set()

    def parse_slice(data: bytes) -> None:
        if len(data) < 32:
            return
        magic = struct.unpack_from("<I", data, 0)[0]
        if magic == 0xFEEDFACF:  # 64-bit LE
            ncmds = struct.unpack_from("<I", data, 16)[0]
            off = 32
        elif magic == 0xFEEDFACE:  # 32-bit LE
            ncmds = struct.unpack_from("<I", data, 16)[0]
            off = 28
        else:
            return

        for _ in range(ncmds):
            if off + 8 > len(data):
                break
            cmd, cmdsize = struct.unpack_from("<II", data, off)
            if cmdsize == 0 or off + cmdsize > len(data):
                break
            if cmd in (0xC, 0xD, 0x18, 0x80000018, 0x8000001C):
                str_off = struct.unpack_from("<I", data, off + 8)[0]
                if str_off < cmdsize:
                    val = (
                        data[off + str_off : off + cmdsize]
                        .split(b"\x00", 1)[0]
                        .decode("utf-8", errors="replace")
                    )
                    if cmd == 0xD:
                        id_dylibs.add(val)
                    elif cmd == 0x8000001C:
                        rpaths.add(val)
                    else:
                        load_dylibs.add(val)
            off += cmdsize

    magic_be = struct.unpack_from(">I", buf, 0)[0]
    if magic_be == 0xCAFEBABE:
        nfat = struct.unpack_from(">I", buf, 4)[0]
        for i in range(nfat):
            _, _, offset, size, _ = struct.unpack_from(">IIIII", buf, 8 + i * 20)
            parse_slice(buf[offset : offset + size])
    else:
        parse_slice(buf)

    return id_dylibs, load_dylibs, rpaths


def rewrite_dylib_path(dep: str) -> str | None:
    if dep == "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate":
        return "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
    if any(dep.startswith(p) for p in SYSTEM_PREFIXES):
        return None
    if dep.startswith("/Library/") or dep.startswith("/usr/"):
        return "/var/jb" + dep
    return None


CPU_TYPE_ARM64 = 0x0100000C


def extract_64bit_slices(buf: bytes) -> list[tuple[int, int, int, bytes]]:
    """
    Returns list of (cputype, cpusubtype, align, slice_bytes) for 64-bit slices.
    If the binary is already thin 64-bit, returns a single entry with cputype=0.
    """
    magic_be = struct.unpack_from(">I", buf, 0)[0]
    if magic_be == 0xCAFEBABE:
        nfat = struct.unpack_from(">I", buf, 4)[0]
        slices: list[tuple[int, int, int, bytes]] = []
        for i in range(nfat):
            cputype, cpusubtype, offset, size, align = struct.unpack_from(
                ">IIIII", buf, 8 + i * 20
            )
            if cputype == CPU_TYPE_ARM64:
                slices.append((cputype, cpusubtype, align, buf[offset : offset + size]))
        return slices

    magic_le = struct.unpack_from("<I", buf, 0)[0]
    if magic_le == 0xFEEDFACF:
        return [(0, 0, 14, buf)]
    return []


def build_fat_macho(slices: list[tuple[int, int, int, bytes]]) -> bytes:
    """Reassembles thin Mach-O slices into a standard big-endian FAT Mach-O binary."""
    if len(slices) == 1:
        return slices[0][3]

    header_size = 8 + 20 * len(slices)
    fat_arches: list[bytes] = []
    body = bytearray()
    current_offset = header_size

    for cputype, cpusubtype, align, data in slices:
        page = 1 << max(align, 12)
        pad = (page - (current_offset % page)) % page
        if pad:
            body.extend(b"\x00" * pad)
            current_offset += pad
        fat_arches.append(
            struct.pack(">IIIII", cputype, cpusubtype, current_offset, len(data), align)
        )
        body.extend(data)
        current_offset += len(data)

    return struct.pack(">II", 0xCAFEBABE, len(slices)) + b"".join(fat_arches) + bytes(body)


def patch_thin_slice(
    slice_bytes: bytes, label: str, install_name_tool: str
) -> tuple[bytes, bool]:
    """Patches a single thin 64-bit Mach-O slice using install_name_tool."""
    with tempfile.NamedTemporaryFile(delete=False) as tf:
        tf.write(slice_bytes)
        tmp_path = Path(tf.name)
    try:
        id_dylibs, load_dylibs, rpaths = parse_macho_commands(tmp_path)
        args: list[str] = []

        for dylib_id in sorted(id_dylibs):
            new_id = rewrite_dylib_path(dylib_id)
            if new_id:
                args.extend(["-id", new_id])

        needs_rpath = False
        for dep in sorted(load_dylibs):
            new_dep = rewrite_dylib_path(dep)
            if new_dep:
                args.extend(["-change", dep, new_dep])
                if new_dep.startswith("@rpath/"):
                    needs_rpath = True

        if needs_rpath:
            for rp in ("/var/jb/Library/Frameworks", "/var/jb/usr/lib"):
                if rp not in rpaths:
                    args.extend(["-add_rpath", rp])

        if not args:
            return slice_bytes, False

        print(f"Patching Mach-O slice: {label} ({' '.join(args)})")
        subprocess.check_call([install_name_tool, *args, str(tmp_path)])
        return tmp_path.read_bytes(), True
    finally:
        tmp_path.unlink(missing_ok=True)


def patch_macho(path: Path, install_name_tool: str, ldid: str) -> None:
    orig_buf = path.read_bytes()
    slices = extract_64bit_slices(orig_buf)
    if not slices:
        return

    patched_slices: list[tuple[int, int, int, bytes]] = []
    any_modified = len(slices) > 0 and struct.unpack_from(">I", orig_buf, 0)[0] == 0xCAFEBABE
    for idx, (cputype, cpusubtype, align, data) in enumerate(slices):
        label = f"{path.name}[{idx}:sub={hex(cpusubtype)}]"
        new_data, modified = patch_thin_slice(data, label, install_name_tool)
        if modified:
            any_modified = True
        patched_slices.append((cputype, cpusubtype, align, new_data))

    if not any_modified:
        return

    path.write_bytes(build_fat_macho(patched_slices))
    subprocess.check_call([ldid, "-S", str(path)])


def update_control(control_path: Path) -> None:
    lines = control_path.read_text(encoding="utf-8", errors="replace").splitlines()
    out: list[str] = []
    arch_replaced = False

    for line in lines:
        lower = line.lower()
        # Strip empty fields like "Replaces:" or "dev:" that have no value
        if ":" in line and not line.startswith((" ", "\t")):
            key, val = line.split(":", 1)
            if val.strip() == "":
                continue
        if lower.startswith("architecture:"):
            out.append("Architecture: iphoneos-arm64")
            arch_replaced = True
        else:
            out.append(line)

    if not arch_replaced:
        out.append("Architecture: iphoneos-arm64")

    control_path.write_text("\n".join(out) + "\n", encoding="utf-8")


def repack(input_deb: Path, output_deb: Path) -> None:
    install_name_tool = find_tool(["llvm-install-name-tool", "install_name_tool"])
    ldid = find_tool(["ldid"])

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp) / "pkg"
        subprocess.check_call(["dpkg-deb", "-R", str(input_deb), str(work)])

        # Move payload directories into var/jb/
        jb_root = work / "var" / "jb"
        jb_root.mkdir(parents=True, exist_ok=True)
        for child in list(work.iterdir()):
            if child.name in ("DEBIAN", "var"):
                continue
            shutil.move(str(child), str(jb_root / child.name))

        # Update DEBIAN/control
        update_control(work / "DEBIAN" / "control")

        # Replace binary Mach-O postinst/postrm with safe rootless shell scripts
        for script_name in ("postinst", "postrm"):
            script_path = work / "DEBIAN" / script_name
            if script_path.exists() and is_macho(script_path):
                print(f"Replacing Mach-O {script_name} with rootless shell script")
                script_path.write_text(ROOTLESS_POST_SCRIPT, encoding="utf-8")
                script_path.chmod(0o755)

        # Patch all Mach-O binaries inside var/jb/
        for file_path in sorted(jb_root.rglob("*")):
            if is_macho(file_path):
                patch_macho(file_path, install_name_tool, ldid)

        # Ensure standard DEBIAN directory permissions
        debian_dir = work / "DEBIAN"
        debian_dir.chmod(0o755)
        for item in debian_dir.iterdir():
            if item.name == "control":
                item.chmod(0o644)
            elif item.is_file():
                mode = item.stat().st_mode
                if mode & stat.S_IXUSR:
                    item.chmod(0o755)

        output_deb.parent.mkdir(parents=True, exist_ok=True)
        subprocess.check_call(["dpkg-deb", "-Zxz", "-b", str(work), str(output_deb)])
        print(f"Built rootless .deb: {output_deb}")


def main() -> None:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <input_rootful.deb> <output_rootless.deb>", file=sys.stderr)
        sys.exit(1)
    repack(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())


if __name__ == "__main__":
    main()
