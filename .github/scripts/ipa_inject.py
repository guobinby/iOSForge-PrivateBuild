#!/usr/bin/env python3
"""Helpers for the private IPA injection workflow."""

from __future__ import annotations

import argparse
import base64
import binascii
import ipaddress
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile
from xml.parsers.expat import ExpatError
from urllib.parse import urlsplit, urlunsplit


MAX_ENTRIES = 100_000
MAX_TOTAL_BYTES = 2 * 1024 * 1024 * 1024
MAX_ENTRY_BYTES = 500 * 1024 * 1024
DYLIB_SUFFIX = ".dylib"
DYLIB_STEM_MAX_LENGTH = 64
FRAMEWORK_NAME_PATTERN = re.compile(r"^[A-Za-z][A-Za-z0-9._-]{0,63}\.framework$")
BUNDLE_ID_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]{1,254}$")
VERSION_PATTERN = re.compile(r"^[0-9]+(?:\.[0-9]+){0,3}$")
CONFIG_SIZE = 96
CONFIG_SLOT_SIZE = 128
CONFIG_XOR_KEYS = bytes((0x5A, 0x3C, 0x7E, 0x91, 0xB2, 0xD4, 0xF0, 0x1B))
URL_SLOT_PREFIX = "__ENCRYPTED_URL_PLACEHOLDER_128B_"
KEY_SLOT_PREFIX = "__ENCRYPTED_KEY_PLACEHOLDER_128B_"

ICON_VARIANTS = {
    "AuthAppIcon20x20.png": (20, 20),
    "AuthAppIcon20x20@2x.png": (40, 40),
    "AuthAppIcon20x20@3x.png": (60, 60),
    "AuthAppIcon29x29.png": (29, 29),
    "AuthAppIcon29x29@2x.png": (58, 58),
    "AuthAppIcon29x29@3x.png": (87, 87),
    "AuthAppIcon40x40.png": (40, 40),
    "AuthAppIcon40x40@2x.png": (80, 80),
    "AuthAppIcon40x40@3x.png": (120, 120),
    "AuthAppIcon60x60@2x.png": (120, 120),
    "AuthAppIcon60x60@3x.png": (180, 180),
    "AuthAppIcon76x76.png": (76, 76),
    "AuthAppIcon76x76@2x.png": (152, 152),
    "AuthAppIcon83.5x83.5@2x.png": (167, 167),
}

MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce",
    b"\xce\xfa\xed\xfe",
    b"\xfe\xed\xfa\xcf",
    b"\xcf\xfa\xed\xfe",
    b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca",
    b"\xca\xfe\xba\xbf",
    b"\xbf\xba\xfe\xca",
}

LC_CODE_SIGNATURE = 0x1D
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
FAT_CIGAM = 0xBEBAFECA
FAT_CIGAM_64 = 0xBFBAFECA


class InjectionError(RuntimeError):
    pass


def validate_dylib_name(value: str) -> str:
    value = value.strip()
    if not value.endswith(DYLIB_SUFFIX):
        raise InjectionError("Injected dylib name is invalid")
    stem = value[: -len(DYLIB_SUFFIX)]
    if (
        not stem
        or len(stem) > DYLIB_STEM_MAX_LENGTH
        or not stem[0].isalnum()
        or any(not char.isalnum() and char not in "._-" for char in stem)
        or len(value.encode("utf-8")) > 255
    ):
        raise InjectionError("Injected dylib name is invalid")
    return value


def validate_framework_name(value: str) -> str:
    value = value.strip()
    if not FRAMEWORK_NAME_PATTERN.fullmatch(value):
        raise InjectionError("Injected framework name is invalid")
    return value


def validate_bundle_id(value: str) -> str:
    value = value.strip()
    if value and (not BUNDLE_ID_PATTERN.fullmatch(value) or "." not in value):
        raise InjectionError("Bundle ID is invalid")
    return value


def validate_version_value(value: str, label: str) -> str:
    value = value.strip()
    if value and (len(value) > 32 or not VERSION_PATTERN.fullmatch(value)):
        raise InjectionError(f"{label} is invalid")
    return value


def normalize_server_url(value: str) -> str:
    value = value.strip().lstrip("\ufeff")
    if not value:
        raise InjectionError("Authorization server URL is empty")
    if any(char.isspace() or ord(char) < 32 or ord(char) == 127 for char in value):
        raise InjectionError("Authorization server URL contains whitespace or control characters")
    if "\\" in value or "?" in value or "#" in value:
        raise InjectionError("Authorization server URL contains an invalid character")
    if len(value) > 180:
        raise InjectionError("Authorization server URL is too long")

    try:
        parsed = urlsplit(value)
        port = parsed.port
    except (ValueError, binascii.Error) as error:
        raise InjectionError("Authorization server URL has an invalid port") from error

    if (
        parsed.scheme.lower() not in {"http", "https"}
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or parsed.query
        or parsed.fragment
    ):
        raise InjectionError("Authorization server URL is invalid")
    if parsed.hostname != parsed.hostname.strip() or "/" in parsed.hostname:
        raise InjectionError("Authorization server hostname is invalid")
    try:
        ipaddress.ip_address(parsed.hostname)
    except ValueError:
        hostname_pattern = (
            r"^(?=.{1,253}$)"
            r"(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)*"
            r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$"
        )
        if parsed.hostname != "localhost" and not re.fullmatch(hostname_pattern, parsed.hostname):
            raise InjectionError("Authorization server hostname is invalid")
    if parsed.path and not parsed.path.startswith("/"):
        raise InjectionError("Authorization server path is invalid")
    if "//" in parsed.path or re.search(r"(?:^|/)\.{1,2}(?:/|$)", parsed.path):
        raise InjectionError("Authorization server path is invalid")
    if port is not None and not 0 < port <= 65535:
        raise InjectionError("Authorization server port is invalid")

    hostname = parsed.hostname.lower()
    if ":" in hostname:
        hostname = f"[{hostname}]"
    if port is not None and not (
        (parsed.scheme.lower() == "http" and port == 80)
        or (parsed.scheme.lower() == "https" and port == 443)
    ):
        hostname = f"{hostname}:{port}"

    path = parsed.path.rstrip("/")
    return urlunsplit((parsed.scheme.lower(), hostname, path, "", ""))


def encrypt_config(value: str) -> str:
    plain = value.encode("utf-8")[:CONFIG_SIZE].ljust(CONFIG_SIZE, b"\0")
    encrypted = bytes(
        byte ^ CONFIG_XOR_KEYS[index % len(CONFIG_XOR_KEYS)]
        for index, byte in enumerate(plain)
    )
    slot = base64.b64encode(encrypted).decode("ascii").ljust(CONFIG_SLOT_SIZE, "_")
    if len(slot) != CONFIG_SLOT_SIZE:
        raise InjectionError("Authorization config exceeds the runtime slot")
    return slot


def replace_config_slot(text: str, prefix: str, value: str) -> str:
    placeholder = prefix + "_" * (CONFIG_SLOT_SIZE - len(prefix))
    if text.count(placeholder) != 1:
        raise InjectionError(f"AuthDylib config slot is missing or duplicated: {prefix}")
    return text.replace(placeholder, encrypt_config(value), 1)


def decrypt_config(slot: str) -> str:
    encoded = slot.rstrip("_")
    try:
        binary = base64.b64decode(encoded, validate=True)
    except ValueError as error:
        raise InjectionError("Authorization config slot is not valid base64") from error
    if len(binary) != CONFIG_SIZE:
        raise InjectionError("Authorization config slot has an invalid length")
    plain = bytes(
        byte ^ CONFIG_XOR_KEYS[index % len(CONFIG_XOR_KEYS)]
        for index, byte in enumerate(binary)
    )
    return plain.rstrip(b"\0").decode("utf-8")


def verify_auth_config(path: Path, server_url: str, app_key: str) -> None:
    if not path.is_file():
        raise InjectionError(f"AuthDylib does not exist: {path}")
    expected_url = normalize_server_url(server_url)
    expected_key = app_key.strip()
    data = path.read_bytes()
    expected_slots = (
        encrypt_config(expected_url).encode("ascii"),
        encrypt_config(expected_key).encode("ascii"),
    )
    if not all(slot in data for slot in expected_slots):
        raise InjectionError("Compiled AuthDylib config does not match the requested server and app key")


def safe_archive_name(name: str) -> str:
    value = name.replace("\\", "/").rstrip("/")
    if (
        not value
        or value.startswith("/")
        or re.match(r"^[A-Za-z]:", value)
        or any(part in {"", ".", ".."} for part in value.split("/"))
        or any(ord(char) < 32 or ord(char) == 127 for char in value)
    ):
        raise InjectionError(f"Unsafe ZIP path: {name!r}")
    return value


def is_symlink(info: zipfile.ZipInfo) -> bool:
    mode = (info.external_attr >> 16) & 0xFFFF
    return stat.S_ISLNK(mode)


def extract_source(source_zip: Path, destination: Path) -> Path:
    if not source_zip.is_file():
        raise InjectionError(f"Source ZIP does not exist: {source_zip}")
    destination = destination.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    if any(destination.iterdir()):
        raise InjectionError("Source extraction directory must be empty")

    with zipfile.ZipFile(source_zip) as archive:
        infos = archive.infolist()
        if not infos or len(infos) > MAX_ENTRIES:
            raise InjectionError("Source ZIP has an invalid entry count")
        names: list[str] = []
        total = 0
        for info in infos:
            name = safe_archive_name(info.filename)
            if is_symlink(info):
                raise InjectionError(f"Source ZIP contains a symbolic link: {name}")
            if info.file_size > MAX_ENTRY_BYTES:
                raise InjectionError(f"Source ZIP entry exceeds 500 MiB: {name}")
            total += info.file_size
            if total > MAX_TOTAL_BYTES:
                raise InjectionError("Source ZIP expands beyond 2 GiB")
            names.append(name)

        bad = archive.testzip()
        if bad is not None:
            raise InjectionError(f"Source ZIP CRC check failed: {bad}")

        for info in infos:
            name = safe_archive_name(info.filename)
            if name.startswith("__MACOSX/"):
                continue
            target = (destination / name).resolve()
            if not target.is_relative_to(destination):
                raise InjectionError(f"ZIP path escapes extraction root: {name}")
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(info, "r") as source, target.open("xb") as output:
                shutil.copyfileobj(source, output, length=1024 * 1024)
            mode = (info.external_attr >> 16) & 0o777
            if mode:
                target.chmod(mode)

    visible = [name.rstrip("/") for name in names if not name.startswith("__MACOSX/")]
    roots = {name.split("/", 1)[0] for name in visible if name}
    if len(roots) == 1:
        only = next(iter(roots))
        if all(name == only or name.startswith(only + "/") for name in visible) and (destination / only).is_dir():
            return destination / only

    projects = sorted(
        path
        for path in destination.rglob("*")
        if path.is_dir() and path.suffix in {".xcodeproj", ".xcworkspace"}
    )
    if not projects:
        raise InjectionError("Source ZIP contains no .xcodeproj or .xcworkspace")
    return destination


def extract_ipa(source_ipa: Path, destination: Path) -> Path:
    if not source_ipa.is_file():
        raise InjectionError(f"Source IPA does not exist: {source_ipa}")
    destination = destination.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    if any(destination.iterdir()):
        raise InjectionError("IPA extraction directory must be empty")

    links: list[tuple[str, str]] = []
    with zipfile.ZipFile(source_ipa) as archive:
        infos = archive.infolist()
        if not infos or len(infos) > MAX_ENTRIES:
            raise InjectionError("IPA has an invalid entry count")
        seen: set[str] = set()
        total = 0
        payload_seen = False
        for info in infos:
            name = safe_archive_name(info.filename)
            if name in seen:
                raise InjectionError(f"IPA contains a duplicate entry: {name}")
            seen.add(name)
            if info.file_size > MAX_ENTRY_BYTES:
                raise InjectionError(f"IPA entry exceeds 500 MiB: {name}")
            total += info.file_size
            if total > MAX_TOTAL_BYTES * 2:
                raise InjectionError("IPA expands beyond 4 GiB")
            if name == "Payload" or name.startswith("Payload/"):
                payload_seen = True

        bad = archive.testzip()
        if bad is not None:
            raise InjectionError(f"IPA CRC check failed: {bad}")

        for info in infos:
            name = safe_archive_name(info.filename)
            if not (name == "Payload" or name.startswith("Payload/")):
                continue
            target = (destination / name).resolve()
            if not target.is_relative_to(destination):
                raise InjectionError(f"IPA path escapes extraction root: {name}")
            if is_symlink(info):
                if info.file_size > 4096:
                    raise InjectionError(f"IPA symlink target is too large: {name}")
                try:
                    link_target = archive.read(info).decode("utf-8")
                except UnicodeDecodeError as error:
                    raise InjectionError(f"IPA symlink target is not UTF-8: {name}") from error
                validate_symlink_target(destination, name, link_target)
                links.append((name, link_target))
                continue
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(info, "r") as source, target.open("xb") as output:
                shutil.copyfileobj(source, output, length=1024 * 1024)
            mode = (info.external_attr >> 16) & 0o777
            if mode:
                target.chmod(mode)

    if not payload_seen:
        raise InjectionError("IPA has no Payload directory")

    for name, link_target in links:
        target = destination / name
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() or target.is_symlink():
            raise InjectionError(f"IPA symlink conflicts with an existing entry: {name}")
        os.symlink(link_target, target)

    payload = destination / "Payload"
    if not payload.is_dir():
        raise InjectionError("IPA has no Payload directory")
    apps = sorted(path for path in payload.iterdir() if path.is_dir() and path.suffix == ".app")
    if len(apps) != 1:
        raise InjectionError(f"IPA must contain exactly one .app, found {len(apps)}")
    for path in payload.rglob("*"):
        if path.is_symlink() and not path.resolve().is_relative_to(destination):
            raise InjectionError(f"Unsafe symlink in IPA: {path}")
    return payload


def validate_symlink_target(root: Path, entry_name: str, target: str) -> None:
    if not target or "\x00" in target or Path(target).is_absolute():
        raise InjectionError(f"Unsafe symlink target: {entry_name}")
    resolved = (root / entry_name).parent.joinpath(target).resolve()
    if not resolved.is_relative_to(root):
        raise InjectionError(f"Symlink escapes IPA extraction root: {entry_name}")


def configure_auth(source: Path, server_url: str, app_key: str) -> None:
    if source.name == "AuthManager.m":
        runtime_config = source.with_name("AuthRuntimeConfig.m")
        if runtime_config.is_file():
            source = runtime_config
    if not source.is_file():
        raise InjectionError(f"Auth runtime config does not exist: {source}")
    server_url = normalize_server_url(server_url)
    app_key = app_key.strip()
    if not re.fullmatch(r"[A-Za-z0-9._-]{4,64}", app_key):
        raise InjectionError("Authorization app key is invalid")
    text = source.read_text(encoding="utf-8")
    text = replace_config_slot(text, URL_SLOT_PREFIX, server_url)
    text = replace_config_slot(text, KEY_SLOT_PREFIX, app_key)
    if URL_SLOT_PREFIX in text or KEY_SLOT_PREFIX in text:
        raise InjectionError("AuthDylib placeholders were not fully replaced")
    source.write_text(text, encoding="utf-8")


def patch_auth_template(
    template: Path,
    output: Path,
    server_url: str,
    app_key: str,
) -> None:
    if not template.is_file():
        raise InjectionError(f"AuthDylib template does not exist: {template}")
    server_url = normalize_server_url(server_url)
    app_key = app_key.strip()
    if not re.fullmatch(r"[A-Za-z0-9._-]{4,64}", app_key):
        raise InjectionError("Authorization app key is invalid")

    data = template.read_bytes()
    for prefix, value in (
        (URL_SLOT_PREFIX, server_url),
        (KEY_SLOT_PREFIX, app_key),
    ):
        marker = prefix.encode("ascii")
        offsets: list[int] = []
        cursor = 0
        while True:
            offset = data.find(marker, cursor)
            if offset < 0:
                break
            offsets.append(offset)
            cursor = offset + 1
        if not offsets:
            raise InjectionError(f"AuthDylib config slot is missing: {prefix}")
        for offset in offsets:
            end = data.find(b"\0", offset)
            if end < 0 or end - offset != CONFIG_SLOT_SIZE:
                raise InjectionError(f"AuthDylib config slot has an invalid length: {prefix}")
        replacement = encrypt_config(value).encode("ascii")
        patched = bytearray(data)
        for offset in offsets:
            patched[offset:offset + CONFIG_SLOT_SIZE] = replacement
        data = bytes(patched)

    if URL_SLOT_PREFIX.encode("ascii") in data or KEY_SLOT_PREFIX.encode("ascii") in data:
        raise InjectionError("AuthDylib placeholders were not fully replaced")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(data)
    output.chmod(0o755)
    verify_auth_config(output, server_url, app_key)


def macho_architectures(path: Path) -> set[str]:
    data = path.read_bytes()[:4096]
    if len(data) < 8:
        raise InjectionError(f"File is too small to be Mach-O: {path}")
    magic_be = struct.unpack(">I", data[:4])[0]
    cpu_names = {
        7: "i386",
        0x01000007: "x86_64",
        12: "arm",
        0x0100000C: "arm64",
        0x0100000C | 0x02000000: "arm64e",
    }
    fat_magics = {FAT_MAGIC, FAT_MAGIC_64, FAT_CIGAM, FAT_CIGAM_64}
    if magic_be in fat_magics:
        endian = ">" if magic_be in {FAT_MAGIC, FAT_MAGIC_64} else "<"
        is_64 = magic_be in {FAT_MAGIC_64, FAT_CIGAM_64}
        entry_size = 32 if is_64 else 20
        _, count = struct.unpack_from(endian + "II", data, 0)
        if count <= 0 or count > 64 or len(data) < 8 + count * entry_size:
            raise InjectionError(f"Invalid Mach-O FAT header: {path}")
        result: set[str] = set()
        for index in range(count):
            offset = 8 + index * entry_size
            cpu = struct.unpack_from(endian + "I", data, offset)[0]
            result.add(cpu_names.get(cpu, f"cpu-{cpu}"))
        return result
    little = struct.unpack("<I", data[:4])[0]
    big = struct.unpack(">I", data[:4])[0]
    if little in {0xFEEDFACE, 0xFEEDFACF} or big in {0xFEEDFACE, 0xFEEDFACF}:
        endian = "<" if little in {0xFEEDFACE, 0xFEEDFACF} else ">"
        cpu = struct.unpack(endian + "I", data[4:8])[0]
        return {cpu_names.get(cpu, f"cpu-{cpu}")}
    raise InjectionError(f"Not a Mach-O file: {path}")


def read_bundle_plist(app: Path) -> dict:
    info_plist = app / "Info.plist"
    if not info_plist.is_file():
        raise InjectionError(f"App Info.plist does not exist: {app}")
    try:
        with info_plist.open("rb") as source:
            info = plistlib.load(source)
    except (OSError, plistlib.InvalidFileException, ExpatError) as error:
        raise InjectionError(f"Unable to parse App Info.plist: {app}") from error
    if not isinstance(info, dict):
        raise InjectionError(f"App Info.plist has an invalid root object: {app}")
    executable_name = info.get("CFBundleExecutable")
    bundle_id = info.get("CFBundleIdentifier")
    if (
        not isinstance(executable_name, str)
        or not executable_name
        or "/" in executable_name
        or "\\" in executable_name
    ):
        raise InjectionError("CFBundleExecutable is invalid")
    if not isinstance(bundle_id, str) or not bundle_id:
        raise InjectionError("CFBundleIdentifier is invalid")
    return info


def read_bundle_info(app: Path) -> tuple[str, str]:
    info = read_bundle_plist(app)
    return info["CFBundleExecutable"], info["CFBundleIdentifier"]


def write_bundle_info(info_plist: Path, info: dict) -> None:
    try:
        is_binary = info_plist.read_bytes()[:8] == b"bplist00"
        with tempfile.NamedTemporaryFile(
            prefix=".Info-",
            suffix=".plist",
            dir=info_plist.parent,
            delete=False,
        ) as handle:
            temporary = Path(handle.name)
        try:
            with temporary.open("wb") as output:
                plistlib.dump(
                    info,
                    output,
                    fmt=plistlib.FMT_BINARY if is_binary else plistlib.FMT_XML,
                    sort_keys=False,
                )
            os.chmod(temporary, 0o644)
            os.replace(temporary, info_plist)
        finally:
            temporary.unlink(missing_ok=True)
    except (OSError, TypeError, ValueError) as error:
        raise InjectionError(f"Unable to update App Info.plist: {info_plist}") from error


def icon_reference_names(info: dict) -> set[str]:
    names: set[str] = set()

    def add_values(value) -> None:
        if isinstance(value, str):
            names.add(value)
        elif isinstance(value, list):
            names.update(item for item in value if isinstance(item, str))

    add_values(info.get("CFBundleIconFiles"))
    for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
        container = info.get(key)
        if not isinstance(container, dict):
            continue
        primary = container.get("CFBundlePrimaryIcon")
        if isinstance(primary, dict):
            add_values(primary.get("CFBundleIconFiles"))
            add_values(primary.get("CFBundleIconName"))
    return {name for name in names if name and "/" not in name and "\\" not in name}


def png_dimensions(path: Path) -> tuple[int, int] | None:
    try:
        with path.open("rb") as handle:
            header = handle.read(24)
    except OSError:
        return None
    if (
        len(header) < 24
        or header[:8] != b"\x89PNG\r\n\x1a\n"
        or header[12:16] != b"IHDR"
    ):
        return None
    width, height = struct.unpack(">II", header[16:24])
    if width <= 0 or height <= 0 or width > 8192 or height > 8192:
        return None
    return width, height


def replace_app_icon(app: Path, source_icon: Path, info: dict, sips_path: Path) -> list[str]:
    if not source_icon.is_file():
        raise InjectionError(f"App icon does not exist: {source_icon}")
    if not sips_path.is_file():
        raise InjectionError(f"sips executable does not exist: {sips_path}")

    written: set[str] = set()
    with tempfile.TemporaryDirectory(prefix="iosforge-icon-") as directory:
        work = Path(directory) / "icon.png"
        subprocess_run(
            [str(sips_path), "-s", "format", "png", str(source_icon), "--out", str(work)],
            capture=True,
        )
        if not work.is_file() or work.stat().st_size <= 0:
            raise InjectionError("Unable to convert app icon to PNG")

        existing: set[str] = {path.name for path in app.glob("AppIcon*.png") if path.is_file()}
        for name in icon_reference_names(info):
            existing.update(path.name for path in app.glob(name + "*.png") if path.is_file())

        for name in sorted(existing):
            target = app / name
            dimensions = png_dimensions(target)
            if dimensions is None:
                continue
            width, height = dimensions
            subprocess_run(
                [
                    str(sips_path),
                    "-z",
                    str(height),
                    str(width),
                    str(work),
                    "--out",
                    str(target),
                ],
                capture=True,
            )
            written.add(name)

        for name, (width, height) in ICON_VARIANTS.items():
            target = app / name
            subprocess_run(
                [
                    str(sips_path),
                    "-z",
                    str(height),
                    str(width),
                    str(work),
                    "--out",
                    str(target),
                ],
                capture=True,
            )
            written.add(name)

    info.pop("CFBundleIconName", None)
    info["CFBundleIconFiles"] = [
        "AuthAppIcon20x20",
        "AuthAppIcon29x29",
        "AuthAppIcon40x40",
        "AuthAppIcon60x60",
        "AuthAppIcon76x76",
        "AuthAppIcon83.5x83.5",
    ]
    info["CFBundleIcons"] = {
        "CFBundlePrimaryIcon": {
            "CFBundleIconFiles": ["AuthAppIcon60x60"],
            "UIPrerenderedIcon": False,
        }
    }
    info["CFBundleIcons~ipad"] = {
        "CFBundlePrimaryIcon": {
            "CFBundleIconFiles": ["AuthAppIcon76x76", "AuthAppIcon83.5x83.5"],
            "UIPrerenderedIcon": False,
        }
    }
    return sorted(written)


def modify_bundle_metadata(
    app: Path,
    *,
    bundle_id: str = "",
    short_version: str = "",
    build_number: str = "",
    icon: Path | None = None,
    sips_path: Path = Path("/usr/bin/sips"),
) -> dict:
    app = app.resolve()
    if app.suffix != ".app" or not app.is_dir():
        raise InjectionError(f"Expected one .app directory: {app}")
    bundle_id = validate_bundle_id(bundle_id)
    short_version = validate_version_value(short_version, "Short version")
    build_number = validate_version_value(build_number, "Build number")

    info = read_bundle_plist(app)
    executable = info["CFBundleExecutable"]
    original_bundle_id = info["CFBundleIdentifier"]
    changed = False
    if bundle_id:
        info["CFBundleIdentifier"] = bundle_id
        changed = True
    if short_version:
        info["CFBundleShortVersionString"] = short_version
        changed = True
    if build_number:
        info["CFBundleVersion"] = build_number
        changed = True

    icons: list[str] = []
    if icon is not None:
        icons = replace_app_icon(app, icon, info, sips_path)
        changed = True
    if changed:
        write_bundle_info(app / "Info.plist", info)

    return {
        "app": app.name,
        "executable": executable,
        "original_bundle_id": original_bundle_id,
        "bundle_id": str(info.get("CFBundleIdentifier", original_bundle_id)),
        "short_version": str(info.get("CFBundleShortVersionString", "")),
        "build_number": str(info.get("CFBundleVersion", "")),
        "icons": icons,
    }


def inspect_ipa(app: Path, expected_bundle_id: str = "") -> dict:
    app = app.resolve()
    if app.suffix != ".app" or not app.is_dir():
        raise InjectionError(f"Expected one .app directory: {app}")
    executable_name, bundle_id = read_bundle_info(app)
    expected_bundle_id = expected_bundle_id.strip()
    if expected_bundle_id and bundle_id != expected_bundle_id:
        raise InjectionError(
            f"Bundle ID mismatch: IPA={bundle_id}, expected={expected_bundle_id}"
        )
    executable = app / executable_name
    if not executable.is_file():
        raise InjectionError(f"Bundle executable does not exist: {executable_name}")
    macho_architectures(executable)
    return {
        "app_name": app.name,
        "bundle_id": bundle_id,
        "executable": executable_name,
    }


def strip_signature_metadata(app: Path) -> None:
    app = app.resolve()
    if app.suffix != ".app" or not app.is_dir():
        raise InjectionError(f"Expected one .app directory: {app}")
    for directory, dirs, _ in os.walk(app, topdown=True, followlinks=False):
        folder = Path(directory)
        for name in list(dirs):
            path = folder / name
            if path.is_symlink():
                continue
            if name in {"_CodeSignature", "SC_Info"}:
                if not path.resolve().is_relative_to(app):
                    raise InjectionError(f"Signature directory escapes app bundle: {path}")
                shutil.rmtree(path)
                dirs.remove(name)


def is_macho_file(path: Path) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    try:
        with path.open("rb") as handle:
            return handle.read(4) in MACHO_MAGICS
    except OSError:
        return False


def macho_files(app: Path) -> list[Path]:
    app = app.resolve()
    if app.suffix != ".app" or not app.is_dir():
        raise InjectionError(f"Expected one .app directory: {app}")
    return sorted(
        path
        for directory, dirs, files in os.walk(app, followlinks=False)
        for name in files
        for path in [Path(directory) / name]
        if is_macho_file(path)
    )


def _macho_slices(data: bytes) -> list[tuple[int, int]]:
    if len(data) < 4:
        raise InjectionError("Mach-O file is too small")
    magic = struct.unpack_from(">I", data, 0)[0]
    fat_magics = {FAT_MAGIC, FAT_MAGIC_64, FAT_CIGAM, FAT_CIGAM_64}
    if magic not in fat_magics:
        return [(0, len(data))]

    endian = ">" if magic in {FAT_MAGIC, FAT_MAGIC_64} else "<"
    is_64 = magic in {FAT_MAGIC_64, FAT_CIGAM_64}
    entry_size = 32 if is_64 else 20
    if len(data) < 8:
        raise InjectionError("Mach-O FAT header is truncated")
    count = struct.unpack_from(endian + "I", data, 4)[0]
    if count <= 0 or count > 64 or len(data) < 8 + count * entry_size:
        raise InjectionError("Mach-O FAT header is invalid")

    slices: list[tuple[int, int]] = []
    for index in range(count):
        offset = 8 + index * entry_size
        if is_64:
            _, _, slice_offset, slice_size, _, _ = struct.unpack_from(
                endian + "IIQQII", data, offset
            )
        else:
            _, _, slice_offset, slice_size, _ = struct.unpack_from(
                endian + "IIIII", data, offset
            )
        if (
            slice_size <= 0
            or slice_offset <= 0
            or slice_offset + slice_size > len(data)
        ):
            raise InjectionError("Mach-O FAT slice is outside the file")
        slices.append((slice_offset, slice_size))
    return slices


def _strip_thin_code_signature(data: bytearray, base: int, size: int) -> bool:
    if size < 28 or base + size > len(data):
        raise InjectionError("Mach-O slice is truncated")
    raw_magic = bytes(data[base:base + 4])
    if raw_magic in {b"\xce\xfa\xed\xfe", b"\xcf\xfa\xed\xfe"}:
        endian = "<"
        is_64 = raw_magic == b"\xcf\xfa\xed\xfe"
    elif raw_magic in {b"\xfe\xed\xfa\xce", b"\xfe\xed\xfa\xcf"}:
        endian = ">"
        is_64 = raw_magic == b"\xfe\xed\xfa\xcf"
    else:
        raise InjectionError("Mach-O slice has an invalid magic")

    header_size = 32 if is_64 else 28
    if size < header_size:
        raise InjectionError("Mach-O slice header is truncated")
    ncmds = struct.unpack_from(endian + "I", data, base + 16)[0]
    sizeofcmds = struct.unpack_from(endian + "I", data, base + 20)[0]
    if ncmds > 100_000 or sizeofcmds > size - header_size:
        raise InjectionError("Mach-O load commands are invalid")

    cursor = base + header_size
    commands_end = cursor + sizeofcmds
    kept = bytearray()
    kept_count = 0
    removed = False
    for _ in range(ncmds):
        if cursor + 8 > commands_end:
            raise InjectionError("Mach-O load command is truncated")
        command, command_size = struct.unpack_from(endian + "II", data, cursor)
        if (
            command_size < 8
            or command_size % 4
            or cursor + command_size > commands_end
        ):
            raise InjectionError("Mach-O load command size is invalid")
        if command == LC_CODE_SIGNATURE:
            removed = True
        else:
            kept.extend(data[cursor:cursor + command_size])
            kept_count += 1
        cursor += command_size

    if removed:
        data[base + header_size:commands_end] = kept.ljust(sizeofcmds, b"\0")
        struct.pack_into(endian + "I", data, base + 16, kept_count)
        struct.pack_into(endian + "I", data, base + 20, len(kept))
    return removed


def strip_macho_signatures(app: Path) -> list[str]:
    files = macho_files(app)
    if not files:
        raise InjectionError("No Mach-O files found in app bundle")

    stripped: list[str] = []
    for path in files:
        data = bytearray(path.read_bytes())
        changed = False
        for base, size in _macho_slices(data):
            changed = _strip_thin_code_signature(data, base, size) or changed
        if changed:
            path.write_bytes(data)
        stripped.append(path.relative_to(app.resolve()).as_posix())
    return stripped


def verify_macho_unsigned(
    app: Path,
    otool: Path = Path("/usr/bin/otool"),
) -> list[str]:
    files = macho_files(app)
    if not files:
        raise InjectionError("No Mach-O files found in app bundle")
    if not otool.is_file():
        raise InjectionError(f"otool executable does not exist: {otool}")

    verified: list[str] = []
    for path in files:
        result = subprocess.run(
            [str(otool), "-l", str(path)],
            check=False,
            text=True,
            capture_output=True,
        )
        if result.returncode != 0:
            detail = " ".join(f"{result.stdout}\n{result.stderr}".split())
            raise InjectionError(
                f"Unable to inspect {path.relative_to(app.resolve()).as_posix()}: "
                f"{detail}"
            )
        if "LC_CODE_SIGNATURE" in result.stdout:
            raise InjectionError(
                "Embedded code signature still exists: "
                f"{path.relative_to(app.resolve()).as_posix()}"
            )
        verified.append(path.relative_to(app.resolve()).as_posix())
    return verified


def inject_executable(
    app: Path,
    dylib: Path,
    insert_dylib: Path,
    dylib_name: str,
) -> Path:
    if app.suffix != ".app" or not app.is_dir():
        raise InjectionError(f"Expected one .app directory: {app}")
    if not dylib.is_file() or not insert_dylib.is_file():
        raise InjectionError("Dylib or insert_dylib executable is missing")
    dylib_name = validate_dylib_name(dylib_name)
    load_path = f"@executable_path/Frameworks/{dylib_name}"
    executable_name = read_bundle_executable(app / "Info.plist")
    executable = app / executable_name
    if not executable.is_file():
        raise InjectionError(f"Bundle executable does not exist: {executable_name}")
    app_archs = macho_architectures(executable)
    dylib_archs = macho_architectures(dylib)
    if not app_archs.intersection(dylib_archs):
        raise InjectionError(f"No compatible architecture: app={sorted(app_archs)}, dylib={sorted(dylib_archs)}")

    frameworks = app / "Frameworks"
    frameworks.mkdir(parents=True, exist_ok=True)
    destination = frameworks / dylib_name
    if destination.exists() or destination.is_symlink():
        raise InjectionError(f"Host app already contains Frameworks/{dylib_name}")
    shutil.copy2(dylib, destination)
    os.chmod(destination, 0o755)
    result = subprocess_run(
        [
            str(insert_dylib),
            "--strip-codesig",
            "--inplace",
            "--all-yes",
            load_path,
            str(executable),
        ],
        capture=True,
    )
    if result.stdout:
        print(result.stdout, end="", file=sys.stderr)
    if result.stderr:
        print(result.stderr, end="", file=sys.stderr)
    return executable


def inject_framework(
    app: Path,
    dylib: Path,
    insert_dylib: Path,
    framework_name: str,
) -> Path:
    if app.suffix != ".app" or not app.is_dir():
        raise InjectionError(f"Expected one .app directory: {app}")
    if not dylib.is_file() or not insert_dylib.is_file():
        raise InjectionError("Framework binary or insert_dylib executable is missing")
    framework_name = validate_framework_name(framework_name)
    framework_executable = framework_name[: -len(".framework")]
    load_path = (
        f"@executable_path/Frameworks/{framework_name}/{framework_executable}"
    )
    executable_name = read_bundle_executable(app / "Info.plist")
    executable = app / executable_name
    if not executable.is_file():
        raise InjectionError(f"Bundle executable does not exist: {executable_name}")
    app_archs = macho_architectures(executable)
    framework_archs = macho_architectures(dylib)
    if not app_archs.intersection(framework_archs):
        raise InjectionError(
            f"No compatible architecture: app={sorted(app_archs)}, "
            f"framework={sorted(framework_archs)}"
        )

    framework = app / "Frameworks" / framework_name
    if framework.exists() or framework.is_symlink():
        raise InjectionError(f"Host app already contains Frameworks/{framework_name}")
    framework.mkdir(parents=True)
    destination = framework / framework_executable
    shutil.copy2(dylib, destination)
    os.chmod(destination, 0o755)
    info = {
        "CFBundleDevelopmentRegion": "en",
        "CFBundleExecutable": framework_executable,
        "CFBundleIdentifier": f"com.iosforge.{framework_executable}",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": framework_executable,
        "CFBundlePackageType": "FMWK",
        "CFBundleShortVersionString": "1.0.0",
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "CFBundleVersion": "1",
        "MinimumOSVersion": "12.0",
    }
    with (framework / "Info.plist").open("wb") as handle:
        plistlib.dump(info, handle, fmt=plistlib.FMT_BINARY, sort_keys=False)

    result = subprocess_run(
        [
            str(insert_dylib),
            "--strip-codesig",
            "--inplace",
            "--all-yes",
            load_path,
            str(executable),
        ],
        capture=True,
    )
    if result.stdout:
        print(result.stdout, end="", file=sys.stderr)
    if result.stderr:
        print(result.stderr, end="", file=sys.stderr)
    return executable


def read_bundle_executable(info_plist: Path) -> str:
    result = subprocess_run(["/usr/libexec/PlistBuddy", "-c", "Print :CFBundleExecutable", str(info_plist)], capture=True)
    value = result.stdout.strip()
    if not value or "/" in value or "\\" in value:
        raise InjectionError("CFBundleExecutable is invalid")
    return value


def subprocess_run(command: list[str], *, capture: bool = False):
    return subprocess.run(command, check=True, text=True, capture_output=capture)


def package_ipa(payload: Path, output: Path) -> None:
    if payload.name != "Payload" or not payload.is_dir():
        raise InjectionError("IPA staging directory must contain Payload")
    apps = sorted(path for path in payload.iterdir() if path.is_dir() and path.suffix == ".app")
    if len(apps) != 1:
        raise InjectionError(f"IPA must contain exactly one .app, found {len(apps)}")
    output = output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(prefix=".ipa-", suffix=".tmp", dir=output.parent, delete=False) as handle:
        temporary = Path(handle.name)
    try:
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            archive.write(payload, "Payload/")
            for directory, dirs, files in os.walk(payload, followlinks=False):
                folder = Path(directory)
                dirs.sort()
                files.sort()
                for name in dirs + files:
                    path = folder / name
                    member = path.relative_to(payload.parent).as_posix()
                    if path.is_symlink():
                        target = os.readlink(path)
                        if Path(target).is_absolute() or not path.resolve().is_relative_to(payload):
                            raise InjectionError(f"Unsafe symlink in app bundle: {path}")
                        info = zipfile.ZipInfo(member)
                        info.create_system = 3
                        info.external_attr = (stat.S_IFLNK | 0o777) << 16
                        archive.writestr(info, os.fsencode(target))
                    elif path.is_dir():
                        archive.write(path, member + "/")
                    elif path.is_file():
                        archive.write(path, member)
                    else:
                        raise InjectionError(f"Unsupported app bundle entry: {path}")
        os.replace(temporary, output)
    finally:
        temporary.unlink(missing_ok=True)


def verify_ipa(
    ipa: Path,
    executable_name: str | None = None,
    dylib_name: str | None = None,
    framework_name: str | None = None,
) -> Path:
    with zipfile.ZipFile(ipa) as archive:
        if archive.testzip() is not None:
            raise InjectionError("Final IPA CRC check failed")
        entries = archive.namelist()
        if not any(name.startswith("Payload/") for name in entries):
            raise InjectionError("Final IPA has no Payload directory")
        app_roots = {name.split("/")[1] for name in entries if name.startswith("Payload/") and "/" in name[8:]}
        apps = [name for name in app_roots if name.endswith(".app")]
        if len(apps) != 1:
            raise InjectionError("Final IPA must contain exactly one app")
        app = apps[0]
        if executable_name:
            if not dylib_name and not framework_name:
                raise InjectionError(
                    "Dylib or framework name is required when verifying the executable"
                )
            prefix = f"Payload/{app}/"
            required = {f"{prefix}{executable_name}"}
            if dylib_name:
                required.add(f"{prefix}Frameworks/{validate_dylib_name(dylib_name)}")
            if framework_name:
                framework_name = validate_framework_name(framework_name)
                framework_executable = framework_name[: -len(".framework")]
                required.add(
                    f"{prefix}Frameworks/{framework_name}/{framework_executable}"
                )
                required.add(f"{prefix}Frameworks/{framework_name}/Info.plist")
            missing = sorted(required.difference(entries))
            if missing:
                raise InjectionError("Final IPA is missing: " + ", ".join(missing))
        return Path("Payload") / app


def main() -> int:
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)

    extract = subparsers.add_parser("extract-source")
    extract.add_argument("source_zip", type=Path)
    extract.add_argument("destination", type=Path)

    extract_ipa_parser = subparsers.add_parser("extract-ipa")
    extract_ipa_parser.add_argument("source_ipa", type=Path)
    extract_ipa_parser.add_argument("destination", type=Path)

    inspect_ipa_parser = subparsers.add_parser("inspect-ipa")
    inspect_ipa_parser.add_argument("app", type=Path)
    inspect_ipa_parser.add_argument("--bundle-id", default="")
    inspect_ipa_parser.add_argument("--info-output", type=Path)

    strip_signature = subparsers.add_parser("strip-signature-metadata")
    strip_signature.add_argument("app", type=Path)

    strip_macho = subparsers.add_parser("strip-macho-signatures")
    strip_macho.add_argument("app", type=Path)
    strip_macho.add_argument(
        "--codesign",
        type=Path,
        default=Path("/usr/bin/codesign"),
    )

    verify_macho = subparsers.add_parser("verify-unsigned-macho")
    verify_macho.add_argument("app", type=Path)
    verify_macho.add_argument(
        "--otool",
        type=Path,
        default=Path("/usr/bin/otool"),
    )

    auth = subparsers.add_parser("configure-auth")
    auth.add_argument("source", type=Path)
    auth.add_argument("server_url")
    auth.add_argument("app_key")

    template_auth = subparsers.add_parser("patch-auth-template")
    template_auth.add_argument("template", type=Path)
    template_auth.add_argument("output", type=Path)
    template_auth.add_argument("server_url")
    template_auth.add_argument("app_key")

    verify_auth = subparsers.add_parser("verify-auth-config")
    verify_auth.add_argument("path", type=Path)
    verify_auth.add_argument("server_url")
    verify_auth.add_argument("app_key")

    modify_bundle = subparsers.add_parser("modify-bundle")
    modify_bundle.add_argument("app", type=Path)
    modify_bundle.add_argument("--bundle-id", default="")
    modify_bundle.add_argument("--short-version", default="")
    modify_bundle.add_argument("--build-number", default="")
    modify_bundle.add_argument("--icon", type=Path)
    modify_bundle.add_argument("--sips", type=Path, default=Path("/usr/bin/sips"))

    inject = subparsers.add_parser("inject")
    inject.add_argument("app", type=Path)
    inject.add_argument("dylib", type=Path)
    inject.add_argument("insert_dylib", type=Path)
    inject.add_argument("--dylib-name", required=True)

    inject_framework_parser = subparsers.add_parser("inject-framework")
    inject_framework_parser.add_argument("app", type=Path)
    inject_framework_parser.add_argument("dylib", type=Path)
    inject_framework_parser.add_argument("insert_dylib", type=Path)
    inject_framework_parser.add_argument("--framework-name", required=True)

    package = subparsers.add_parser("package-ipa")
    package.add_argument("payload", type=Path)
    package.add_argument("output", type=Path)

    verify = subparsers.add_parser("verify-ipa")
    verify.add_argument("ipa", type=Path)
    verify.add_argument("--executable", default="")
    verify.add_argument("--dylib-name", default="")
    verify.add_argument("--framework-name", default="")

    args = parser.parse_args()
    try:
        if args.command == "extract-source":
            print(extract_source(args.source_zip, args.destination))
        elif args.command == "extract-ipa":
            print(extract_ipa(args.source_ipa, args.destination))
        elif args.command == "inspect-ipa":
            info = inspect_ipa(args.app, args.bundle_id)
            if args.info_output:
                args.info_output.write_text(
                    json.dumps(info, ensure_ascii=False, indent=2) + "\n",
                    encoding="utf-8",
                )
            print(json.dumps(info, ensure_ascii=False))
        elif args.command == "strip-signature-metadata":
            strip_signature_metadata(args.app)
            print(args.app.resolve())
        elif args.command == "strip-macho-signatures":
            print(
                json.dumps(
                    {
                        "app": args.app.resolve().name,
                        "stripped": strip_macho_signatures(args.app),
                    },
                    ensure_ascii=False,
                    indent=2,
                )
            )
        elif args.command == "verify-unsigned-macho":
            print(
                json.dumps(
                    {
                        "app": args.app.resolve().name,
                        "verified": verify_macho_unsigned(
                            args.app,
                            args.otool,
                        ),
                    },
                    ensure_ascii=False,
                    indent=2,
                )
            )
        elif args.command == "configure-auth":
            configure_auth(args.source, args.server_url, args.app_key)
        elif args.command == "patch-auth-template":
            patch_auth_template(
                args.template,
                args.output,
                args.server_url,
                args.app_key,
            )
            print(args.output.resolve())
        elif args.command == "verify-auth-config":
            verify_auth_config(args.path, args.server_url, args.app_key)
            print(json.dumps({"verified": True}, ensure_ascii=False))
        elif args.command == "modify-bundle":
            info = modify_bundle_metadata(
                args.app,
                bundle_id=args.bundle_id,
                short_version=args.short_version,
                build_number=args.build_number,
                icon=args.icon,
                sips_path=args.sips,
            )
            print(json.dumps(info, ensure_ascii=False, indent=2))
        elif args.command == "inject":
            print(
                inject_executable(
                    args.app,
                    args.dylib,
                    args.insert_dylib,
                    args.dylib_name,
                )
            )
        elif args.command == "inject-framework":
            print(
                inject_framework(
                    args.app,
                    args.dylib,
                    args.insert_dylib,
                    args.framework_name,
                )
            )
        elif args.command == "package-ipa":
            package_ipa(args.payload, args.output)
            print(args.output.resolve())
        elif args.command == "verify-ipa":
            print(
                verify_ipa(
                    args.ipa,
                    args.executable or None,
                    args.dylib_name or None,
                    args.framework_name or None,
                )
            )
        return 0
    except (
        InjectionError,
        OSError,
        zipfile.BadZipFile,
        ValueError,
        subprocess.CalledProcessError,
    ) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
