#!/usr/bin/env python3
"""Read package name, version, label and SDK levels from an APK without the Android SDK.

Parses the binary AndroidManifest.xml (AXML) directly. Standard library only.
Usage: python3 tools/apkinfo.py path/to/app.apk
"""
import json
import struct
import sys
import zipfile

RES_STRING_POOL = 0x0001
RES_XML_START_ELEMENT = 0x0102
TYPE_STRING = 0x03
TYPE_INT_DEC = 0x10
TYPE_INT_HEX = 0x11
TYPE_REFERENCE = 0x01

ANDROID_NS = "http://schemas.android.com/apk/res/android"


def _string_pool(buf, off):
    _, header_size, _ = struct.unpack_from("<HHI", buf, off)
    count, _style_count, flags, strings_start, _ = struct.unpack_from("<IIIII", buf, off + 8)
    utf8 = bool(flags & (1 << 8))
    offsets = struct.unpack_from("<%dI" % count, buf, off + header_size)
    base = off + strings_start
    out = []
    for o in offsets:
        p = base + o
        if utf8:
            n = buf[p]
            p += 2 if n & 0x80 else 1  # utf16 length (skipped)
            n = buf[p]
            if n & 0x80:
                n = ((n & 0x7F) << 8) | buf[p + 1]
                p += 2
            else:
                p += 1
            out.append(buf[p:p + n].decode("utf-8", "replace"))
        else:
            n = struct.unpack_from("<H", buf, p)[0]
            p += 2
            if n & 0x8000:
                n = ((n & 0x7FFF) << 16) | struct.unpack_from("<H", buf, p)[0]
                p += 2
            out.append(buf[p:p + n * 2].decode("utf-16-le", "replace"))
    return out


def parse_manifest(buf):
    """Return {element_name: [ {attr: value}, ... ]} for manifest, uses-sdk, application."""
    magic, header_size, _ = struct.unpack_from("<HHI", buf, 0)
    if magic != 0x0003:
        raise ValueError("not a binary AndroidManifest.xml")
    strings = []
    off = header_size
    found = {}
    while off < len(buf):
        ctype, chdr, csize = struct.unpack_from("<HHI", buf, off)
        if csize == 0:
            break
        if ctype == RES_STRING_POOL:
            strings = _string_pool(buf, off)
        elif ctype == RES_XML_START_ELEMENT:
            ext = off + chdr
            _ns, name, attr_start, attr_size, attr_count = struct.unpack_from("<iiHHH", buf, ext)
            tag = strings[name]
            attrs = {}
            a = ext + attr_start
            for i in range(attr_count):
                p = a + i * attr_size
                ans, aname, raw, _vsize, _res0, dtype, data = struct.unpack_from("<iiiHBBI", buf, p)
                key = strings[aname]
                if dtype == TYPE_STRING:
                    val = strings[data]
                elif dtype in (TYPE_INT_DEC, TYPE_INT_HEX):
                    val = struct.unpack("<i", struct.pack("<I", data))[0]
                elif dtype == TYPE_REFERENCE:
                    val = "@0x%08x" % data
                elif raw >= 0:
                    val = strings[raw]
                else:
                    val = data
                attrs[key] = val
            found.setdefault(tag, []).append(attrs)
        off += csize
    return found


def apk_info(path):
    with zipfile.ZipFile(path) as z:
        m = parse_manifest(z.read("AndroidManifest.xml"))
    manifest = m["manifest"][0]
    sdk = (m.get("uses-sdk") or [{}])[0]
    app = (m.get("application") or [{}])[0]
    label = app.get("label")
    return {
        "packageName": manifest["package"],
        "versionCode": int(manifest.get("versionCode", 0)),
        "versionName": str(manifest.get("versionName", "")),
        "minSdk": sdk.get("minSdkVersion"),
        "targetSdk": sdk.get("targetSdkVersion"),
        "label": label if isinstance(label, str) and not label.startswith("@") else None,
    }


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: apkinfo.py <file.apk>")
    print(json.dumps(apk_info(sys.argv[1]), indent=2))
