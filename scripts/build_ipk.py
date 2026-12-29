#!/usr/bin/env python3
"""Zero-dependency OpenWrt .ipk (noarch/all) package builder for luci-app-cfedge."""

import gzip
import io
import os
import stat
import sys
import tarfile
from pathlib import Path

PKG_NAME = "luci-app-cfedge"
PKG_VERSION = "1.0.0-1"
EXEC_FILES = {
    "etc/init.d/cfedge",
    "etc/uci-defaults/99-cfedge",
    "usr/bin/cfedge",
    "usr/lib/cfedge/cfedge.sh",
    "usr/libexec/rpcd/luci.cfedge",
}


def make_tar_gz(entries):
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
            for arcname, data, mode in entries:
                ti = tarfile.TarInfo(name=arcname)
                ti.size = len(data)
                ti.mode = mode
                ti.uid = 0
                ti.gid = 0
                ti.uname = "root"
                ti.gname = "root"
                ti.mtime = 0
                tf.addfile(ti, io.BytesIO(data))
    return buf.getvalue()


def build_ipk(repo_root: Path, out_dir: Path) -> Path:
    root_dir = repo_root / "root"
    if not root_dir.is_dir():
        raise FileNotFoundError(f"Missing root directory: {root_dir}")

    data_entries = []
    installed_size = 0
    for path in sorted(root_dir.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(root_dir).as_posix()
        raw = path.read_bytes().replace(b"\r\n", b"\n")
        mode = 0o755 if rel in EXEC_FILES else 0o644
        data_entries.append((f"./{rel}", raw, mode))
        installed_size += len(raw)

    data_tar_gz = make_tar_gz(data_entries)

    control_txt = (
        f"Package: {PKG_NAME}\n"
        f"Version: {PKG_VERSION}\n"
        f"Depends: libc, luci-base, curl, rpcd\n"
        f"Section: luci\n"
        f"Architecture: all\n"
        f"Installed-Size: {installed_size}\n"
        f"Maintainer: sixgod-Code\n"
        f"Description: LuCI2 app for Cloudflare edge preferred IP probing, "
        f"VPS CDN fronting, CF Workers multi-region fallback, and OpenClash hot-reload.\n"
    ).encode("utf-8")

    conffiles_txt = b"/etc/config/cfedge\n"

    postinst_txt = (
        "#!/bin/sh\n"
        "[ -n \"${IPKG_INSTROOT}\" ] && exit 0\n"
        "sh /etc/uci-defaults/99-cfedge >/dev/null 2>&1 || true\n"
        "/etc/init.d/rpcd restart >/dev/null 2>&1 || true\n"
        "rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/ 2>/dev/null || true\n"
        "exit 0\n"
    ).encode("utf-8")

    prerm_txt = (
        "#!/bin/sh\n"
        "[ -n \"${IPKG_INSTROOT}\" ] && exit 0\n"
        "/etc/init.d/cfedge stop >/dev/null 2>&1 || true\n"
        "/etc/init.d/cfedge disable >/dev/null 2>&1 || true\n"
        "exit 0\n"
    ).encode("utf-8")

    control_tar_gz = make_tar_gz([
        ("./control", control_txt, 0o644),
        ("./conffiles", conffiles_txt, 0o644),
        ("./postinst", postinst_txt, 0o755),
        ("./prerm", prerm_txt, 0o755),
    ])

    ipk_bytes = make_tar_gz([
        ("./debian-binary", b"2.0\n", 0o644),
        ("./control.tar.gz", control_tar_gz, 0o644),
        ("./data.tar.gz", data_tar_gz, 0o644),
    ])

    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / f"{PKG_NAME}_{PKG_VERSION}_all.ipk"
    out_path.write_bytes(ipk_bytes)
    return out_path


def main():
    repo_root = Path(__file__).resolve().parent.parent
    out_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else (repo_root / "dist")
    out_path = build_ipk(repo_root, out_dir)
    print(f"Built {out_path} ({out_path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
