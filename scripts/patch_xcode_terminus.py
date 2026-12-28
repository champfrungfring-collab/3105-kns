#!/usr/bin/env python3
"""Add Terminus + XPF sources and linker flags to ThreeOneOSFive.xcodeproj (idempotent)."""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PBX = ROOT / "ThreeOneOSFive.xcodeproj" / "project.pbxproj"
SRCROOT = "ThreeOneOSFive"

# Mirrors FilzaJailed27 Makefile
REL_SOURCES = [
    "terminus_bridge.m",
    "kpf/patchfinder.m",
    "terminus/krw/krw.m",
    "terminus/krw/krw_api.m",
    "terminus/krw/krw_private.m",
    "terminus/krw/krw_ane_read.m",
    "terminus/krw/krw_ane_write.m",
    "terminus/krw/krw_bulk.m",
    "terminus/krw/krw_socket.m",
    "terminus/krw/krw_util.m",
    "terminus/krw/transport.m",
    "terminus/krw/hwx_layout.m",
    "terminus/krw/target.m",
    "terminus/krw/krw_ext.m",
    "terminus/krw/sandbox_token.m",
    "terminus/third_party/libgrabkernel2/src/appledb.m",
    "terminus/third_party/libgrabkernel2/src/grabkernel.m",
    "terminus/third_party/libgrabkernel2/src/utils.m",
    "terminus/third_party/partial/src/partial.m",
    "terminus/kaslr/kaslr_slide.c",
    "terminus/kaslr/kernel_layout.c",
    "terminus/kaslr/leak.c",
    "terminus/kpf/kpf.c",
    "XPF/src/xpf.c",
    "XPF/src/common.c",
    "XPF/src/decompress.c",
    "XPF/src/bad_recovery.c",
    "XPF/src/non_ppl.c",
    "XPF/src/ppl.c",
    "XPF/external/ChOma/src/arm64.c",
    "XPF/external/ChOma/src/Base64.c",
    "XPF/external/ChOma/src/BufferedStream.c",
    "XPF/external/ChOma/src/CodeDirectory.c",
    "XPF/external/ChOma/src/CSBlob.c",
    "XPF/external/ChOma/src/DER.c",
    "XPF/external/ChOma/src/DyldSharedCache.c",
    "XPF/external/ChOma/src/Entitlements.c",
    "XPF/external/ChOma/src/Fat.c",
    "XPF/external/ChOma/src/FileStream.c",
    "XPF/external/ChOma/src/Host.c",
    "XPF/external/ChOma/src/MachO.c",
    "XPF/external/ChOma/src/MachOLoadCommand.c",
    "XPF/external/ChOma/src/MemoryStream.c",
    "XPF/external/ChOma/src/PatchFinder.c",
    "XPF/external/ChOma/src/PatchFinder_arm64.c",
    "XPF/external/ChOma/src/Util.c",
    "terminus_utils/file.c",
    "terminus_utils/hexdump.c",
    "terminus_utils/process.c",
]

HWX_TEMPLATES = [
    "read",
    "read_h12",
    "read_h13",
    "read_s6",
    "read_s9",
    "write_max",
    "write_exact6",
    "zero",
    "zero_h12",
    "zero_h18",
    "zero_s6",
    "zero_s9",
]

MARKER = "/* TERMINUS_XCODE_PATCH */"


def file_id(i: int, kind: str) -> str:
    return f"3105T{i:03d}{kind}"


def main() -> int:
    if not PBX.is_file():
        print(f"missing {PBX}", file=sys.stderr)
        return 1
    for rel in REL_SOURCES:
        path = ROOT / SRCROOT / rel
        if not path.is_file():
            print(f"missing source {rel}", file=sys.stderr)
            return 1

    text = PBX.read_text(encoding="utf-8")
    if MARKER in text:
        print("patch_xcode_terminus: already patched")
        return 0

    build_entries: list[str] = []
    file_refs: list[str] = []
    build_file_lines: list[str] = []
    source_ids: list[str] = []

    for i, rel in enumerate(REL_SOURCES):
        name = Path(rel).name
        fid = file_id(i, "F")
        bid = file_id(i, "B")
        ext = Path(rel).suffix.lower()
        isa = "sourcecode.c.objc" if ext in (".m",) else "sourcecode.c.c"
        build_entries.append(f"\t\t{bid} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fid}; }};")
        file_refs.append(
            f'\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {isa}; path = {rel}; sourceTree = "<group>"; }};'
        )
        build_file_lines.append(f"\t\t\t\t{bid},")
        source_ids.append(bid)

    hwx_flags = []
    for t in HWX_TEMPLATES:
        hwx_flags.append(
            f'-Wl,-sectcreate,__HWX__,__{t},$(SRCROOT)/{SRCROOT}/terminus/resources/{t}_template.hwx'
        )
    ld_block = '\n\t\t\t\t"-lz",\n\t\t\t\t"-lcompression",\n\t\t\t\t' + ",\n\t\t\t\t".join(
        f'"{f}"' for f in hwx_flags
    ) + ","

    # Insert PBXBuildFile section entries before "/* End PBXBuildFile section */"
    text = text.replace(
        "/* End PBXBuildFile section */",
        "\n".join(build_entries) + f"\n{MARKER}\n/* End PBXBuildFile section */",
    )

    # File references — append before end PBXFileReference
    text = text.replace(
        "/* End PBXFileReference section */",
        "\n".join(file_refs) + "\n/* End PBXFileReference section */",
    )

    # Sources build phase
    text = text.replace(
        "\t\t\t\t3105M206,\n\t\t\t);",
        "\t\t\t\t3105M206,\n" + "\n".join(build_file_lines) + "\n\t\t\t);",
    )

    # Replace Debug and Release app target settings
    old_ld = '\t\t\t\tOTHER_LDFLAGS = "-lz";'
    new_settings = f"""\t\t\t\tOTHER_LDFLAGS = (
{ld_block}
\t\t\t\t);
\t\t\t\tHEADER_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/terminus/krw",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/terminus/kaslr",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/terminus/kpf",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/terminus/third_party/libgrabkernel2/include",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/terminus/third_party/partial/include",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/XPF/src",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}/XPF/external/ChOma/include",
\t\t\t\t\t"$(SRCROOT)/{SRCROOT}",
\t\t\t\t);
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"grab_kernelcache=terminus_grab_kernelcache",
\t\t\t\t);
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;"""
    if text.count(old_ld) != 2:
        print(f"expected 2 OTHER_LDFLAGS lines, got {text.count(old_ld)}", file=sys.stderr)
        return 1
    text = text.replace(old_ld, new_settings)

    PBX.write_text(text, encoding="utf-8")
    print(f"patch_xcode_terminus: added {len(REL_SOURCES)} sources + HWX linker sections")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())