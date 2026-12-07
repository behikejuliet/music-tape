#!/usr/bin/env python3
"""pack_ipa.py - pack, verify and unpack an unsigned iOS .ipa with the stdlib only.

An .ipa is a zip whose single top-level entry is Payload/<Name>.app/. Nothing
here needs macOS, so the same script runs on the Windows dev box and on the
macOS runner:

    python scripts/pack_ipa.py pack   <AppBundleDir> <OutputIpa>
    python scripts/pack_ipa.py verify <Ipa> [--expect-bundle-id ID]
    python scripts/pack_ipa.py unpack <Ipa> <Dir>

`pack` refuses a bundle that has no Info.plist, no CFBundleExecutable, or an
executable that is not an arm64 Mach-O. It writes Payload/<Name>.app/... with
deflate, keeps symlinks and file modes, and forces 0755 on the main binary
because Windows has no exec bit and iOS will not launch a non-executable file.

`verify` is the gate CI runs after packing: zip integrity, Info.plist parses,
required keys present, executable is a thin 64-bit Mach-O with cputype arm64.

`unpack` extracts for inspection and refuses any entry that would land outside
the target directory.

Exit codes: 0 ok, 1 failure, 2 usage.
"""
from __future__ import annotations

import argparse
import plistlib
import posixpath
import shutil
import struct
import sys
import zipfile
from pathlib import Path

# --------------------------------------------------------------------------- constants

MH_MAGIC = 0xFEEDFACE
MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF

MH_EXECUTE = 2

CPU_TYPE_ARM64 = 0x0100000C
CPU_TYPE_X86_64 = 0x01000007
CPU_NAMES = {
    7: "i386",
    12: "arm",
    CPU_TYPE_X86_64: "x86_64",
    CPU_TYPE_ARM64: "arm64",
}
CPU_SUBTYPE_MASK = 0x00FFFFFF
CPU_SUBTYPE_ARM64E = 2

S_IFDIR = 0o040000
S_IFREG = 0o100000
S_IFLNK = 0o120000

# Fixed timestamp keeps the archive byte-identical across rebuilds.
ZIP_EPOCH = (2020, 1, 1, 0, 0, 0)

REQUIRED_INFO_KEYS = (
    "CFBundleIdentifier",
    "CFBundleExecutable",
    "UILaunchStoryboardName",
    "CFBundleShortVersionString",
)


# --------------------------------------------------------------------------- mach-o

def parse_macho(data: bytes, label: str) -> dict:
    """Parse a thin or fat Mach-O header out of `data`.

    Returns {magic, cputype, cpusubtype, filetype, fat, offset}.
    Raises ValueError when the bytes are not a Mach-O we can read.
    """
    if len(data) < 32:
        raise ValueError(f"{label}: only {len(data)} bytes, too short for a Mach-O header")

    magic = struct.unpack(">I", data[:4])[0]

    if magic in (FAT_MAGIC, FAT_MAGIC_64):
        count = struct.unpack(">I", data[4:8])[0]
        if not 0 < count <= 64:
            raise ValueError(f"{label}: implausible fat arch count {count}")
        step = 32 if magic == FAT_MAGIC_64 else 20
        off = 8
        for _ in range(count):
            if off + step > len(data):
                raise ValueError(f"{label}: truncated fat arch table")
            cpu, _sub, offset, _size = struct.unpack(">iiII", data[off:off + 16])
            if cpu == CPU_TYPE_ARM64:
                return _parse_thin(data, offset, label, fat=True)
            off += step
        raise ValueError(f"{label}: fat binary with no arm64 slice")

    return _parse_thin(data, 0, label, fat=False)


def _parse_thin(data: bytes, offset: int, label: str, fat: bool) -> dict:
    head = data[offset:offset + 32]
    if len(head) < 32:
        raise ValueError(f"{label}: truncated slice at offset {offset}")
    magic = struct.unpack("<I", head[:4])[0]
    if magic == MH_MAGIC_64 or magic == MH_MAGIC:
        cputype, cpusubtype, filetype = struct.unpack("<iiI", head[4:16])
    else:
        swapped = struct.unpack(">I", head[:4])[0]
        if swapped in (MH_MAGIC, MH_MAGIC_64):
            raise ValueError(f"{label}: big-endian Mach-O, not an iOS device binary")
        raise ValueError(f"{label}: bad Mach-O magic 0x{magic:08x}")
    return {
        "magic": magic,
        "cputype": cputype,
        "cpusubtype": cpusubtype,
        "filetype": filetype,
        "fat": fat,
        "offset": offset,
    }


def read_macho(path: Path) -> dict:
    with path.open("rb") as fh:
        return parse_macho(fh.read(1 << 20), path.name)


def cpu_name(cputype: int) -> str:
    return CPU_NAMES.get(cputype, f"cpu{cputype:#010x}")


def subtype_name(cputype: int, cpusubtype: int) -> str:
    sub = cpusubtype & CPU_SUBTYPE_MASK
    if cputype == CPU_TYPE_ARM64 and sub == CPU_SUBTYPE_ARM64E:
        return "arm64e"
    return f"0x{sub:08x}"


# --------------------------------------------------------------------------- bundle walk

def walk(root: Path):
    """Yield every path under `root`, parents first, never following symlinks."""
    for entry in sorted(root.iterdir(), key=lambda p: p.name):
        yield entry
        if entry.is_dir() and not entry.is_symlink():
            yield from walk(entry)


def link_escapes(entry_name: str, target: str, prefix: str) -> bool:
    """True when the symlink at `entry_name` resolves outside `prefix`.

    A bare ".." is not an escape: Frameworks/libX.dylib -> ../libX is the
    normal shape of an embedded framework link. Resolve it and compare.
    """
    if not target or target.startswith("/"):
        return True
    base = entry_name.rsplit("/", 1)[0]
    resolved = posixpath.normpath(posixpath.join(base, target))
    if resolved == ".." or resolved.startswith("../"):
        return True
    return not (resolved + "/").startswith(prefix)


def find_app_prefix(names: list[str]) -> str | None:
    """Return 'Payload/<Name>.app/' from a namelist, or None if ambiguous/missing."""
    found = set()
    for name in names:
        parts = name.split("/")
        if len(parts) >= 2 and parts[0] == "Payload" and parts[1].endswith(".app"):
            found.add(f"Payload/{parts[1]}/")
    if len(found) != 1:
        return None
    return found.pop()


# --------------------------------------------------------------------------- pack

def pack(app_dir: Path, out_ipa: Path) -> int:
    app = app_dir.resolve()
    problems: list[str] = []

    if not app.is_dir():
        print(f"ERROR  not a directory: {app}")
        return 1
    if app.suffix.lower() != ".app":
        problems.append(f"bundle directory must end in .app, got {app.name!r}")

    info: dict = {}
    info_path = app / "Info.plist"
    if not info_path.is_file():
        problems.append(f"missing {info_path}")
    else:
        try:
            info = plistlib.loads(info_path.read_bytes())
        except Exception as exc:  # noqa: BLE001 - any parse failure is fatal
            problems.append(f"Info.plist does not parse: {exc}")

    exe_name = str(info.get("CFBundleExecutable") or "")
    if not exe_name:
        problems.append("Info.plist has no CFBundleExecutable")
    else:
        exe = app / exe_name
        if not exe.is_file():
            problems.append(f"CFBundleExecutable {exe_name!r} is not in the bundle")
        else:
            try:
                header = read_macho(exe)
            except ValueError as exc:
                problems.append(f"CFBundleExecutable is not a Mach-O: {exc}")
            else:
                if header["filetype"] != MH_EXECUTE:
                    problems.append(f"CFBundleExecutable is Mach-O filetype {header['filetype']}, not an executable")
                if header["cputype"] != CPU_TYPE_ARM64:
                    problems.append(f"CFBundleExecutable is {cpu_name(header['cputype'])}, not arm64")

    if problems:
        for problem in problems:
            print(f"ERROR  {problem}")
        print("refusing to pack an invalid bundle")
        return 1

    out_ipa = out_ipa.resolve()
    out_ipa.parent.mkdir(parents=True, exist_ok=True)
    part = out_ipa.with_name(out_ipa.name + ".part")
    if part.exists():
        part.unlink()

    root = f"Payload/{app.name}"
    count = 0

    with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        payload = zipfile.ZipInfo("Payload/", date_time=ZIP_EPOCH)
        payload.external_attr = ((S_IFDIR | 0o755) << 16) | 0x10
        zf.writestr(payload, b"")
        count += 1

        for path in walk(app):
            rel = path.relative_to(app).as_posix()
            arc = f"{root}/{rel}"

            if path.is_symlink():
                zi = zipfile.ZipInfo(arc, date_time=ZIP_EPOCH)
                zi.external_attr = (S_IFLNK | 0o777) << 16
                zi.compress_type = zipfile.ZIP_STORED
                zf.writestr(zi, path.readlink().as_posix().encode())
            elif path.is_dir():
                zi = zipfile.ZipInfo(arc + "/", date_time=ZIP_EPOCH)
                zi.external_attr = ((S_IFDIR | 0o755) << 16) | 0x10
                zi.compress_type = zipfile.ZIP_STORED
                zf.writestr(zi, b"")
            else:
                mode = path.stat().st_mode
                # Windows reports no exec bit, so the main binary and every
                # dylib are forced executable: iOS will not load them otherwise.
                if rel == exe_name or path.suffix == ".dylib":
                    perms = 0o755
                elif mode & 0o111:
                    perms = 0o755
                else:
                    perms = 0o644
                zi = zipfile.ZipInfo(arc, date_time=ZIP_EPOCH)
                zi.external_attr = (S_IFREG | perms) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with path.open("rb") as src, zf.open(zi, "w") as dst:
                    shutil.copyfileobj(src, dst, 1 << 20)
            count += 1

    with zipfile.ZipFile(part) as zf:
        bad = zf.testzip()
        names = zf.namelist()

    if bad is not None:
        part.unlink()
        print(f"ERROR  zip is corrupt at {bad}")
        return 1
    if not names or names[0] != "Payload/":
        part.unlink()
        print("ERROR  first archive entry is not Payload/")
        return 1
    if any(name.startswith("__MACOSX") for name in names):
        part.unlink()
        print("ERROR  __MACOSX leaked into the archive")
        return 1

    part.replace(out_ipa)
    size_mib = out_ipa.stat().st_size / 1048576
    print(f"packed  {out_ipa}")
    print(f"        {count} entries, {size_mib:.2f} MiB, Payload/{app.name}")
    return 0


# --------------------------------------------------------------------------- verify

def verify(ipa: Path, expect_bundle_id: str | None) -> int:
    ipa = ipa.resolve()
    rows: list[tuple[str, str, str]] = []

    def add(item: str, value: str, ok: bool) -> None:
        rows.append((item, value, "ok" if ok else "FAIL"))

    if not ipa.is_file():
        print(f"ERROR  no such file: {ipa}")
        return 1
    if not zipfile.is_zipfile(ipa):
        print(f"ERROR  not a zip archive: {ipa}")
        return 1

    with zipfile.ZipFile(ipa) as zf:
        bad = zf.testzip()
        add("zip integrity", "testzip() clean" if bad is None else f"corrupt at {bad}", bad is None)

        names = zf.namelist()
        add("entries", f"{len(names)}", True)

        prefix = find_app_prefix(names)
        if prefix is None:
            add("Payload app", "no single Payload/*.app", False)
            _print_table(rows)
            print(f"\nFAILED  {ipa}")
            return 1
        add("Payload app", prefix.rstrip("/"), True)

        info_name = prefix + "Info.plist"
        info: dict = {}
        if info_name not in names:
            add("Info.plist", f"missing {info_name}", False)
        else:
            try:
                info = plistlib.loads(zf.read(info_name))
                add("Info.plist", f"parses ({len(info)} keys)", True)
            except Exception as exc:  # noqa: BLE001
                add("Info.plist", f"does not parse: {exc}", False)

        for key in REQUIRED_INFO_KEYS:
            value = str(info.get(key, ""))
            if not value:
                add(key, "<missing>", False)
                continue
            if "$(" in value or "${" in value:
                add(key, f"unexpanded build setting: {value}", False)
                continue
            if key == "CFBundleIdentifier":
                ok = "." in value and " " not in value
            elif key == "CFBundleShortVersionString":
                parts = value.split(".")
                ok = len(parts) >= 2 and all(p.isdigit() for p in parts)
            else:
                ok = True
            add(key, value, ok)

        if expect_bundle_id is not None:
            actual = str(info.get("CFBundleIdentifier", ""))
            add("expected bundle id", f"{expect_bundle_id} (got {actual or '<none>'})",
                actual == expect_bundle_id)

        exe_name = str(info.get("CFBundleExecutable", ""))
        exe_name_in_zip = prefix + exe_name if exe_name else ""
        if not exe_name:
            add("executable entry", "no CFBundleExecutable to look up", False)
        elif exe_name_in_zip not in names:
            add("executable entry", f"missing {exe_name_in_zip}", False)
        else:
            add("executable entry", exe_name_in_zip, True)
            blob = zf.read(exe_name_in_zip)
            try:
                header = parse_macho(blob, exe_name)
            except ValueError as exc:
                add("Mach-O header", str(exc), False)
            else:
                is64 = header["magic"] == MH_MAGIC_64
                add("Mach-O magic", f"0x{header['magic']:08x} ({'64-bit' if is64 else '32-bit'})", is64)
                add("Mach-O filetype", f"{header['filetype']} ({'execute' if header['filetype'] == MH_EXECUTE else 'not execute'})",
                    header["filetype"] == MH_EXECUTE)
                add("cputype", f"0x{header['cputype'] & 0xFFFFFFFF:08x} ({cpu_name(header['cputype'])})",
                    header["cputype"] == CPU_TYPE_ARM64)
                add("cpusubtype", f"0x{header['cpusubtype'] & 0xFFFFFFFF:08x} ({subtype_name(header['cputype'], header['cpusubtype'])})", True)
                add("slice", "fat" if header["fat"] else "thin", not header["fat"])

        # Symlinks must stay inside the bundle, otherwise the app is broken on device.
        escaping = []
        for name in names:
            if not name.startswith(prefix) or name.endswith("/"):
                continue
            info_ = zf.getinfo(name)
            if (info_.external_attr >> 16) & 0xF000 == S_IFLNK:
                target = zf.read(name).decode("utf-8", "replace")
                if link_escapes(name, target, prefix):
                    escaping.append(f"{name} -> {target}")
        add("symlinks", "all relative and inside the bundle" if not escaping else f"escaping: {escaping[0]}",
            not escaping)

    size_mib = ipa.stat().st_size / 1048576
    print(f"ipa     {ipa}")
    print(f"size    {size_mib:.2f} MiB")
    print()
    failed = _print_table(rows)
    print()
    if failed:
        print(f"FAILED  {failed} of {len(rows)} checks")
        return 1
    print(f"OK      {len(rows)} checks passed")
    return 0


def _print_table(rows: list[tuple[str, str, str]]) -> int:
    width_item = max(len(r[0]) for r in rows)
    width_value = max(len(r[1]) for r in rows)
    print(f"{'check'.ljust(width_item)}  {'value'.ljust(width_value)}  result")
    print(f"{'-' * width_item}  {'-' * width_value}  ------")
    failed = 0
    for item, value, result in rows:
        if result != "ok":
            failed += 1
        print(f"{item.ljust(width_item)}  {value.ljust(width_value)}  {result}")
    return failed


# --------------------------------------------------------------------------- unpack

def unpack(ipa: Path, dest_dir: Path) -> int:
    ipa = ipa.resolve()
    if not ipa.is_file():
        print(f"ERROR  no such file: {ipa}")
        return 1
    if not zipfile.is_zipfile(ipa):
        print(f"ERROR  not a zip archive: {ipa}")
        return 1

    dest = dest_dir.resolve()
    dest.mkdir(parents=True, exist_ok=True)

    files = 0
    links = 0
    deferred: list[str] = []

    with zipfile.ZipFile(ipa) as zf:
        prefix = find_app_prefix(zf.namelist())
        if prefix is None:
            print("ERROR  no single Payload/*.app inside the archive")
            return 1

        for info in zf.infolist():
            name = info.filename
            if name.endswith("/"):
                continue
            parts = Path(name).parts
            if name.startswith("/") or ".." in parts:
                print(f"ERROR  refusing entry outside the target: {name}")
                return 1

            target = (dest / name).resolve()
            if target != dest and dest not in target.parents:
                print(f"ERROR  refusing entry outside the target: {name}")
                return 1

            target.parent.mkdir(parents=True, exist_ok=True)
            mode = (info.external_attr >> 16) & 0xFFFF

            if mode & 0xF000 == S_IFLNK:
                link = zf.read(info).decode()
                if link_escapes(name, link, prefix):
                    deferred.append(f"{name} -> {link}")
                    continue
                try:
                    target.symlink_to(link)
                    links += 1
                except OSError:
                    # Windows without developer mode cannot create symlinks.
                    deferred.append(f"{name} -> {link}")
                continue

            with zf.open(info) as src, target.open("wb") as dst:
                shutil.copyfileobj(src, dst, 1 << 20)
            perms = mode & 0o777
            if perms:
                try:
                    target.chmod(perms)
                except OSError:
                    pass
            files += 1

    print(f"unpacked {dest}")
    print(f"         {files} files, {links} symlinks recreated under {prefix}")
    if deferred:
        print(f"         {len(deferred)} symlink(s) not recreated (no privilege on this host):")
        for line in deferred:
            print(f"           {line}")

    plist_path = dest / prefix / "Info.plist"
    if plist_path.is_file():
        try:
            info = plistlib.loads(plist_path.read_bytes())
            print(f"         Info.plist: {info.get('CFBundleIdentifier', '<no id>')} "
                  f"{info.get('CFBundleShortVersionString', '?')}")
        except Exception as exc:  # noqa: BLE001
            print(f"         Info.plist does not parse: {exc}")
            return 1
    else:
        print(f"ERROR  {plist_path} missing after extraction")
        return 1
    return 0


# --------------------------------------------------------------------------- cli

def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="pack_ipa.py",
        description="pack, verify and unpack an unsigned iOS .ipa (stdlib only)",
    )
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("pack", help="wrap a .app bundle into a .ipa")
    p.add_argument("app", type=Path, help="path to the .app bundle directory")
    p.add_argument("ipa", type=Path, help="output .ipa path")

    p = sub.add_parser("verify", help="check a .ipa is structurally installable")
    p.add_argument("ipa", type=Path, help="path to the .ipa")
    p.add_argument("--expect-bundle-id", default=None, help="fail if CFBundleIdentifier differs")

    p = sub.add_parser("unpack", help="extract a .ipa under <dir>/Payload for inspection")
    p.add_argument("ipa", type=Path, help="path to the .ipa")
    p.add_argument("dir", type=Path, help="output directory (Payload/ is created inside it)")

    args = parser.parse_args(argv)

    if args.cmd == "pack":
        return pack(args.app, args.ipa)
    if args.cmd == "verify":
        return verify(args.ipa, args.expect_bundle_id)
    if args.cmd == "unpack":
        return unpack(args.ipa, args.dir)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
