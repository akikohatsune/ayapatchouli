#!/usr/bin/env python3
"""
Generates APT repository metadata (Packages, Packages.gz, Packages.bz2,
Packages.xz, and Release) for Sileo & Zebra (Dopamine rootless compatible).
"""

import bz2
import gzip
import hashlib
import lzma
import os
import subprocess
import sys
from pathlib import Path


RELEASE_HEADER = """Origin: PatchouliDatabase
Label: PatchouliDatabase
Suite: stable
Version: 1.0
Codename: ios
Architectures: iphoneos-arm iphoneos-arm64
Components: main
Description: Let's see... How to take out the black thing in front of me without having to do anything...
"""


def hash_bytes(data: bytes) -> tuple[str, str, str]:
    return (
        hashlib.md5(data).hexdigest(),
        hashlib.sha1(data).hexdigest(),
        hashlib.sha256(data).hexdigest(),
    )


def build_packages(repo_dir: Path, base_url: str) -> bytes:
    debs_dir = repo_dir / "debs"
    deb_files = sorted(debs_dir.glob("*.deb"))
    if not deb_files:
        raise RuntimeError(f"No .deb files found in {debs_dir}")

    entries: list[str] = []
    base_url = base_url.rstrip("/")

    for deb_path in deb_files:
        control = subprocess.check_output(
            ["dpkg-deb", "-f", str(deb_path)], text=True
        ).strip()

        raw = deb_path.read_bytes()
        md5_hex, sha1_hex, sha256_hex = hash_bytes(raw)
        rel_path = f"debs/{deb_path.name}"

        pkg_id = ""
        for line in control.splitlines():
            if line.lower().startswith("package:"):
                pkg_id = line.split(":", 1)[1].strip()
                break

        # Strip empty control fields (e.g. "Replaces:" with no value)
        cleaned_lines = []
        for line in control.splitlines():
            if ":" in line and not line.startswith((" ", "\t")):
                _, val = line.split(":", 1)
                if val.strip() == "":
                    continue
            cleaned_lines.append(line)
        control = "\n".join(cleaned_lines)

        if pkg_id == "io.github.moeary.iwaratool":
            lines = []
            replaced = False
            for line in control.splitlines():
                if line.lower().startswith("section:"):
                    lines.append("Section: NSFW (dont use)")
                    replaced = True
                else:
                    lines.append(line)
            if not replaced:
                lines.append("Section: NSFW (dont use)")
            control = "\n".join(lines)

        extra_lines = [
            f"Filename: {rel_path}",
            f"Size: {len(raw)}",
            f"MD5sum: {md5_hex}",
            f"SHA1: {sha1_hex}",
            f"SHA256: {sha256_hex}",
        ]

        if base_url and pkg_id:
            native_depiction = repo_dir / "depictions" / "native" / f"{pkg_id}.json"
            web_depiction = repo_dir / "depictions" / "web" / f"{pkg_id}.html"
            pkg_icon = None
            if pkg_id == "com.cokepokes.appstoreplusplus" and (
                repo_dir / "depictions" / "assets" / "appstoreplus" / "icon.png"
            ).exists():
                pkg_icon = f"{base_url}/depictions/assets/appstoreplus/icon.png"

            if web_depiction.exists():
                control = "\n".join(
                    line
                    for line in control.splitlines()
                    if not line.lower().startswith("depiction:")
                )
                extra_lines.append(
                    f"Depiction: {base_url}/depictions/web/{pkg_id}.html"
                )
            if native_depiction.exists() and "SileoDepiction:" not in control:
                extra_lines.append(
                    f"SileoDepiction: {base_url}/depictions/native/{pkg_id}.json"
                )
            if pkg_icon:
                control = "\n".join(
                    line
                    for line in control.splitlines()
                    if not line.lower().startswith("icon:")
                )
                extra_lines.append(f"Icon: {pkg_icon}")
            elif (repo_dir / "CydiaIcon.png").exists() and "Icon:" not in control:
                extra_lines.append(f"Icon: {base_url}/CydiaIcon.png")

        entries.append(control + "\n" + "\n".join(extra_lines))

    return ("\n\n".join(entries) + "\n").encode("utf-8")


def main() -> None:
    if len(sys.argv) < 2:
        print(f"Usage: {sys.argv[0]} <repo_dir> [base_url]", file=sys.stderr)
        sys.exit(1)

    repo_dir = Path(sys.argv[1]).resolve()
    base_url = sys.argv[2].rstrip("/") if len(sys.argv) >= 3 else ""

    if base_url:
        for pattern in ("*.json", "*.html"):
            for target_file in repo_dir.rglob(pattern):
                content = target_file.read_text(encoding="utf-8")
                if "{{BASE_URL}}" in content:
                    target_file.write_text(
                        content.replace("{{BASE_URL}}", base_url), encoding="utf-8"
                    )

    packages_data = build_packages(repo_dir, base_url)

    outputs = {
        "Packages": packages_data,
        "Packages.gz": gzip.compress(packages_data, compresslevel=9),
        "Packages.bz2": bz2.compress(packages_data, compresslevel=9),
        "Packages.xz": lzma.compress(packages_data),
    }

    md5_lines: list[str] = []
    sha1_lines: list[str] = []
    sha256_lines: list[str] = []

    for name, data in outputs.items():
        (repo_dir / name).write_bytes(data)
        md5_hex, sha1_hex, sha256_hex = hash_bytes(data)
        size = len(data)
        md5_lines.append(f" {md5_hex} {size} {name}")
        sha1_lines.append(f" {sha1_hex} {size} {name}")
        sha256_lines.append(f" {sha256_hex} {size} {name}")

    release_content = (
        RELEASE_HEADER
        + "MD5Sum:\n"
        + "\n".join(md5_lines)
        + "\nSHA1:\n"
        + "\n".join(sha1_lines)
        + "\nSHA256:\n"
        + "\n".join(sha256_lines)
        + "\n"
    )
    (repo_dir / "Release").write_text(release_content, encoding="utf-8")
    print(f"Generated APT repo metadata in {repo_dir}")


if __name__ == "__main__":
    main()
