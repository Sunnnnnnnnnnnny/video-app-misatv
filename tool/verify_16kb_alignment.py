#!/usr/bin/env python3
"""Verify 16 KB page-size alignment of the native libs inside an APK.

Android 15+ devices with a 16 KB page size refuse to load a ``.so`` whose
ELF LOAD segments are not 16 KB aligned (``p_align % 16384 != 0``), and
uncompressed ``.so`` entries must also be 16 KB aligned inside the zip
(``zipalign -P 16``) when the loader maps them straight out of the APK.

Checked here, per ``lib/<abi>/*.so`` in the APK:

1. Every ELF LOAD segment has ``p_align % 16384 == 0`` and
   ``p_vaddr % p_align == p_offset % p_align`` (parsed directly, no
   ``readelf`` dependency so it also runs on the CI ubuntu runner).
2. Every *stored* (uncompressed) ``.so`` entry starts at a 16 KB aligned
   offset in the zip. Deflated entries are extracted to ``nativeLibraryDir``
   at install time, so zip alignment does not apply to them; the
   ``extractNativeLibs`` requirement is covered by the workflow's own
   ``verify_android_extract_native_libs.py`` step instead.

Usage: ``python3 tool/verify_16kb_alignment.py <apk>``.
Exit code is non-zero when any library fails, with the offending library
and alignment printed so the failure names the dependency to upgrade
(or the packaging step that must run ``zipalign -P 16``).
"""

import struct
import sys
import tempfile
import zipfile
from pathlib import Path

PAGE = 16384


def check_elf(path: Path) -> list[str]:
    """Return a list of problems for one .so, empty when it is 16 KB clean."""
    problems: list[str] = []
    data = path.read_bytes()
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2:
        return [f"{path.name}: not a 64-bit little-endian ELF"]
    (e_phoff,) = struct.unpack_from("<Q", data, 32)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 54)
    loads = 0
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        if off + 56 > len(data):
            break
        p_type, _flags, p_offset, p_vaddr, _paddr, _fsz, _msz, p_align = (
            struct.unpack_from("<IIQQQQQQ", data, off)
        )
        if p_type != 1:  # PT_LOAD
            continue
        loads += 1
        if p_align % PAGE != 0:
            problems.append(
                f"{path.name}: LOAD segment p_align={hex(p_align)} "
                f"is not a multiple of 16384"
            )
        elif p_vaddr % p_align != p_offset % p_align:
            problems.append(
                f"{path.name}: LOAD segment p_vaddr/p_offset not congruent "
                f"mod p_align={hex(p_align)}"
            )
    if loads == 0:
        problems.append(f"{path.name}: no LOAD segments found")
    return problems


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(f"usage: {argv[0]} <apk>", file=sys.stderr)
        return 2
    apk = Path(argv[1])
    if not apk.is_file():
        print(f"::error::APK not found: {apk}", file=sys.stderr)
        return 2
    problems: list[str] = []
    with zipfile.ZipFile(apk) as zf:
        infos = [
            info
            for info in zf.infolist()
            if info.filename.startswith("lib/")
            and info.filename.endswith(".so")
        ]
        if not infos:
            print("::error::APK contains no lib/*.so entries", file=sys.stderr)
            return 1
        with tempfile.TemporaryDirectory() as tmp:
            for info in infos:
                target = Path(tmp) / Path(info.filename).name
                target.write_bytes(zf.read(info))
                lib_problems = check_elf(target)
                if lib_problems:
                    problems.extend(lib_problems)
                else:
                    print(f"16K OK: {info.filename}")
                if info.compress_type == zipfile.ZIP_STORED:
                    # Local header: 30 bytes + filename + extra.
                    with apk.open("rb") as fh:
                        fh.seek(info.header_offset)
                        header = fh.read(30)
                        _sig, _ver, _flag, _method, _mt, _md, _crc, _csz, _usz, (
                            nlen,
                            elen,
                        ) = struct.unpack("<IHHHHHIIIHH", header)
                    data_start = info.header_offset + 30 + nlen + elen
                    if data_start % PAGE != 0:
                        problems.append(
                            f"{info.filename}: stored .so data starts at "
                            f"zip offset {data_start}, not 16 KB aligned "
                            f"(run zipalign -P 16)"
                        )
                else:
                    print(
                        f"  (deflated entry: extracted at install, "
                        f"zip alignment N/A)"
                    )
    if problems:
        for problem in problems:
            print(f"::error::{problem}", file=sys.stderr)
        print(
            f"16KB alignment FAILED: {len(problems)} problem(s); "
            "see above for the library and alignment to fix",
            file=sys.stderr,
        )
        return 1
    print(f"16KB alignment OK: {len(infos)} native libs checked")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
