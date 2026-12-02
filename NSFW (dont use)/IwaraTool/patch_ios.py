#!/usr/bin/env python3
"""Patch Moeary/IwaraTool for iOS and stage a Flet build directory.

Usage:
    python3 Apps/IwaraTool/patch_ios.py <iwara_repo_dir> <stage_dir>
"""
from __future__ import annotations

import re
import shutil
import sys
from pathlib import Path

APP_PACKAGES = ("core", "presentation", "ui", "data")

IOS_PYPROJECT = """\
[project]
name = "iwaratool"
version = "{version}"
description = "Iwara browser and downloader (iOS)"
requires-python = ">=3.12,<3.13"
dependencies = [
  "flet==1.1.3",
  "flet-video==1.1.3",
  "requests>=2.32.5,<3",
  "cloudscraper>=1.2.71",
]

[tool.flet]
product = "IwaraTool"
artifact = "IwaraTool"
org = "io.github.moeary"
company = "Moeary"
copyright = "Copyright (c) 2026 Moeary. MIT License."

[tool.flet.app]
path = "."
module = "main"

[tool.flet.ios]
extract_packages = ["cloudscraper"]
min_os_version = "15.0"

[tool.flet.ios.info]
UIFileSharingEnabled = true
LSSupportsOpeningDocumentsInPlace = true
NSAppTransportSecurity = {{ NSAllowsArbitraryLoads = true, NSAllowsLocalNetworking = true }}
"""

IOS_STORAGE_PATCH = '''\
async def _prepare_ios_storage(page: ft.Page) -> None:
    """iOS: save downloads into Documents/Downloads (exposed in the Files app)."""
    docs = None
    try:
        docs = await ft.StoragePaths().get_application_documents_directory()
    except Exception:
        logger.warning("No iOS documents directory", exc_info=True)
    target = (Path(docs) / DOWNLOAD_FOLDER) if docs else (Path(app_data_dir()) / DOWNLOAD_FOLDER)
    cache = Path(app_data_dir()) / CACHE_FOLDER
    if await asyncio.to_thread(prepare_cache_dir, cache):
        app_config.image_cache_dir = str(cache)
    if not using_default_folder():
        return
    try:
        target.mkdir(parents=True, exist_ok=True)
    except OSError:
        logger.exception("Cannot create %s", target)
        return
    app_config.set_ui_value(AUTO_KEY, str(target))
    if str(app_config.download_dir or "") == str(target):
        return
    app_config.download_dir = str(target)
    from ...core.download.manager import download_manager

    await asyncio.to_thread(download_manager.apply_config)


async def prepare_phone_storage(page: ft.Page) -> None:
    """Android & iOS: configure phone download and cache folders."""
    if page.platform == ft.PagePlatform.IOS:
        await _prepare_ios_storage(page)
        return
    if page.platform != ft.PagePlatform.ANDROID:
        return'''


def _ignore(_dir: str, names: list[str]) -> set[str]:
    return {name for name in names if name == "__pycache__" or name.endswith((".pyc", ".pyo"))}


def read_version(repo_dir: Path) -> str:
    text = (repo_dir / "app" / "version.py").read_text(encoding="utf-8")
    match = re.search(r'__version__\s*=\s*"([^"]+)"', text)
    if not match:
        raise SystemExit("app/version.py has no __version__")
    return match.group(1)


def patch_storage(stage_dir: Path) -> None:
    storage_py = stage_dir / "app" / "ui" / "platform" / "storage.py"
    text = storage_py.read_text(encoding="utf-8")
    target = (
        'async def prepare_phone_storage(page: ft.Page) -> None:\n'
        '    """Android: downloads and the image cache to ``Download/IwaraTool`` (see the module notes)."""\n'
        '    if page.platform != ft.PagePlatform.ANDROID:\n'
        '        return'
    )
    if target not in text:
        # Fallback regex in case upstream docstring changes slightly
        pattern = re.compile(
            r'async def prepare_phone_storage\(page: ft\.Page\) -> None:\n'
            r'(?:    """.*?"""\n)?'
            r'    if page\.platform != ft\.PagePlatform\.ANDROID:\n'
            r'        return',
            re.DOTALL,
        )
        new_text, count = pattern.subn(IOS_STORAGE_PATCH, text, count=1)
        if count != 1:
            raise SystemExit("Could not locate prepare_phone_storage() in storage.py")
    else:
        new_text = text.replace(target, IOS_STORAGE_PATCH, 1)
    storage_py.write_text(new_text, encoding="utf-8")


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(f"Usage: {sys.argv[0]} <iwara_repo_dir> <stage_dir>")

    repo_dir = Path(sys.argv[1]).resolve()
    stage_dir = Path(sys.argv[2]).resolve()
    version = read_version(repo_dir)

    if stage_dir.exists():
        shutil.rmtree(stage_dir)
    (stage_dir / "app").mkdir(parents=True)

    shutil.copy2(repo_dir / "main.py", stage_dir / "main.py")
    for module in (repo_dir / "app").glob("*.py"):
        shutil.copy2(module, stage_dir / "app" / module.name)
    for package in APP_PACKAGES:
        shutil.copytree(repo_dir / "app" / package, stage_dir / "app" / package, ignore=_ignore)

    (stage_dir / "assets").mkdir()
    shutil.copy2(repo_dir / "app" / "icon.png", stage_dir / "assets" / "icon.png")

    patch_storage(stage_dir)

    (stage_dir / "pyproject.toml").write_text(
        IOS_PYPROJECT.format(version=version),
        encoding="utf-8",
    )

    print(version)


if __name__ == "__main__":
    main()
