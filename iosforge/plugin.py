from __future__ import annotations

import os
from pathlib import Path
import re
import shutil
import struct
import tempfile
import unicodedata

from .manifest import Manifest
from .process import BuildError, command_path, run


def patched_sdk(theos_root: Path) -> tuple[str, Path]:
    candidates = []
    for sdk in (theos_root / "sdks").glob("iPhoneOS*.sdk"):
        match = re.fullmatch(r"iPhoneOS(\d+(?:\.\d+)*)\.sdk", sdk.name)
        if match and (sdk / "System/Library/PrivateFrameworks/Preferences.framework/Preferences.tbd").is_file():
            candidates.append((tuple(map(int, match[1].split("."))), match[1], sdk))
    if not candidates:
        raise BuildError("Theos patched SDK is missing Preferences.framework. Re-run environment setup; an unpatched Xcode SDK cannot build preference bundles.")
    _, version, path = max(candidates)
    return version, path


def _check_control_line_endings(project_dir: Path) -> None:
    # Theos gives the project-root control file priority over any layout.
    # Custom layouts are left to Theos so we do not guess which file it uses.
    control = project_dir / "control"
    if not control.is_file():
        return
    with control.open("rb") as source:
        if any(b"\r" in line for line in source):
            raise BuildError(f"Theos control 文件包含 CRLF 或 CR 换行：{control}。请改用 Unix LF 换行后重新构建。")


def _packages(project: Path) -> dict[Path, tuple[int, int, int]]:
    folder = project / "packages"
    if folder.is_symlink():
        raise BuildError("Theos 的 packages 目录不能是符号链接。")
    packages = {}
    for path in folder.glob("*.deb"):
        if path.is_symlink() or not path.is_file():
            continue
        info = path.stat()
        packages[path] = (info.st_ino, info.st_size, info.st_mtime_ns)
    return packages


def _build_package(manifest: Manifest) -> Path:
    if manifest.theos_project_dir is None:
        raise BuildError("No Theos project configured")
    project_dir = manifest.theos_project_dir
    if not (project_dir / "Makefile").exists():
        raise BuildError(f"Theos Makefile not found in {project_dir}")
    _check_control_line_endings(project_dir)

    theos_root = manifest.theos_root or (Path(os.environ["THEOS"]) if os.environ.get("THEOS") else None)
    if theos_root is None:
        raise BuildError("Set THEOS or configure [theos].root before building a plugin")
    if not theos_root.exists():
        raise BuildError(f"Theos root does not exist: {theos_root}")
    sdk_version, sdk_path = patched_sdk(theos_root)
    print(f"Theos patched SDK: {sdk_version} ({sdk_path}); private framework stubs verified.", flush=True)

    make = shutil.which("gmake") or command_path("make")
    before = _packages(project_dir)
    run([
        make, "package", "FINALPACKAGE=1", f"THEOS={theos_root}",
        f"TARGET=iphone:clang:{sdk_version}:{manifest.minimum_ios}",
        f"SYSROOT={sdk_path}", f"ISYSROOT={sdk_path}",
        f"ARCHS={' '.join(manifest.theos_archs)}",
        f"THEOS_PACKAGE_SCHEME={'' if manifest.package_scheme == 'rootful' else 'rootless'}",
    ], cwd=project_dir)
    packages = sorted(path for path, stamp in _packages(project_dir).items() if before.get(path) != stamp)
    if not packages:
        raise BuildError("Theos 没有在 packages/ 生成新的 .deb 文件，请检查 Makefile 的 package 目标。")
    if len(packages) != 1:
        names = "、".join(path.name for path in packages)
        raise BuildError(f"本次构建生成多个 .deb 文件，无法确定目标包。请单独构建所需子工程。候选文件为 {names}")
    if not packages[0].stat().st_size:
        raise BuildError(f"Theos 生成的 .deb 文件为空，请检查打包步骤。文件为 {packages[0].name}")
    return packages[0]


def _copy_outputs(files: list[Path], output_dir: Path) -> list[Path]:
    """Stage all copies before replacing any finished plugin files."""
    names = {unicodedata.normalize("NFC", path.name).casefold() for path in files}
    if len(names) != len(files):
        raise BuildError("包内存在同名 dylib，无法安全地合并输出。请调整插件名称。")
    output_dir.mkdir(parents=True, exist_ok=True)
    results = [output_dir / source.name for source in files]
    with tempfile.TemporaryDirectory(prefix=".iosforge-", dir=output_dir) as folder:
        stage = Path(folder)
        for source, result in zip(files, results):
            if source.is_symlink() or not source.is_file() or not source.stat().st_size:
                raise BuildError(f"插件产物为空或不是普通文件。请检查 {source.name}")
            if result.is_symlink() or (result.exists() and not result.is_file()):
                raise BuildError(f"产物位置已被符号链接或目录占用。请检查 {result}")
            shutil.copy2(source, stage / source.name)
        # A second rename can fail even after staging succeeded (e.g. a locked
        # DLL). Keep the previous set intact on ordinary replacement failures.
        backups = stage / "previous"
        backups.mkdir()
        for result in results:
            if result.exists():
                shutil.copy2(result, backups / result.name)
        replaced: list[Path] = []
        try:
            for result in results:
                os.replace(stage / result.name, result)
                replaced.append(result)
        except OSError:
            for result in reversed(replaced):
                backup = backups / result.name
                if backup.exists():
                    os.replace(backup, result)
                else:
                    result.unlink(missing_ok=True)
            raise
    return results


def build_deb(manifest: Manifest, output_dir: Path) -> list[Path]:
    return _copy_outputs([_build_package(manifest)], output_dir)


def build_plugin(manifest: Manifest, output_dir: Path) -> list[Path]:
    package = _build_package(manifest)
    return extract_dylibs(package, output_dir)


def extract_dylibs(package: Path, output_dir: Path, *, include_package: bool = False) -> list[Path]:
    dpkg_deb = command_path("dpkg-deb")
    with tempfile.TemporaryDirectory(prefix="iosforge-dylib-") as folder:
        extracted = Path(folder) / "package"
        run([dpkg_deb, "--extract", package, extracted])
        dylibs = sorted(extracted.rglob("*.dylib"))
        if not dylibs:
            raise BuildError(f"Theos package contains no .dylib: {package}")
        return _copy_outputs([package, *dylibs] if include_package else dylibs, output_dir)


def build_all(manifest: Manifest, output_dir: Path) -> list[Path]:
    return extract_dylibs(_build_package(manifest), output_dir, include_package=True)


FRAMEWORK_BUNDLE = "ttfauthdy.framework"
FRAMEWORK_EXECUTABLE = "ttfauthdy"
FRAMEWORK_ARCHIVE = "ttfauthdy.framework.tar.gz"


def _rewrite_macho_slice(data: bytes, slice_base: int, command_offset: int) -> int | None:
    """Rewrite LC_ID_DYLIB in place inside a raw Mach-O bytearray slice."""
    if len(data) < 28:
        raise BuildError("Framework 主程序头不完整")
    little_magic = struct.unpack_from("<I", data, 0)[0]
    big_magic = struct.unpack_from(">I", data, 0)[0]
    if little_magic in (0xFEEDFACF, 0xFEEDFACE):
        endian = "<"
        magic = little_magic
    elif big_magic in (0xFEEDFACF, 0xFEEDFACE):
        endian = ">"
        magic = big_magic
    else:
        raise BuildError("Framework 主程序不是可识别的 Mach-O")
    is64 = magic == 0xFEEDFACF
    header_size = 32 if is64 else 28
    if len(data) < header_size:
        raise BuildError("Framework 主程序头不完整")
    ncmds = struct.unpack_from(endian + "I", data, 16)[0]
    sizeofcmds = struct.unpack_from(endian + "I", data, 20)[0]
    if ncmds < 1 or sizeofcmds < 8 or header_size + sizeofcmds > len(data):
        raise BuildError("Framework 主程序 Load Command 头无效")

    commands: list[bytes] = []
    cursor = header_size
    end = cursor + sizeofcmds
    for _ in range(ncmds):
        if cursor + 8 > end:
            raise BuildError("Framework 主程序 Load Command 截断")
        cmd, cmdsize = struct.unpack_from(endian + "II", data, cursor)
        if cmdsize < 8 or cursor + cmdsize > end:
            raise BuildError("Framework 主程序 Load Command 长度无效")
        commands.append(bytes(data[cursor:cursor + cmdsize]))
        cursor += cmdsize
    if cursor != end:
        raise BuildError("Framework 主程序 Load Command 总长度不一致")

    id_indexes = [
        index for index, command in enumerate(commands)
        if struct.unpack_from(endian + "I", command, 0)[0] == 0x0D
    ]
    if len(id_indexes) != 1:
        raise BuildError("Framework 主程序必须且只能包含一个 LC_ID_DYLIB")

    minimum = 1 << 62
    q = "Q" if endian == "<" else "Q"
    for command in commands:
        cmd = struct.unpack_from(endian + "I", command, 0)[0]
        if cmd == 0x19 and is64:
            segname = command[8:24].split(b"\0", 1)[0]
            vmaddr, vmsize, fileoff, filesize, maxprot, initprot, nsects, flags = struct.unpack_from(
                endian + "QQQQIIII", command, 24
            )
            if fileoff > 0:
                minimum = min(minimum, fileoff)
            for index in range(nsects):
                section = command[72 + index * 80:72 + index * 80 + 52]
                offset = struct.unpack_from(endian + "I", section, 48)[0]
                if offset > 0:
                    minimum = min(minimum, offset)
        elif cmd == 0x01 and not is64:
            vmaddr, vmsize, fileoff, filesize, maxprot, initprot, nsects, flags = struct.unpack_from(
                endian + "IIIIIIII", command, 24
            )
            if fileoff > 0:
                minimum = min(minimum, fileoff)
            for index in range(nsects):
                section = command[56 + index * 68:56 + index * 68 + 44]
                offset = struct.unpack_from(endian + "I", section, 32)[0]
                if offset > 0:
                    minimum = min(minimum, offset)
    if minimum == (1 << 62):
        raise BuildError("Framework 主程序找不到数据区起点")

    install_name = f"@rpath/{FRAMEWORK_BUNDLE}/{FRAMEWORK_EXECUTABLE}".encode("ascii")
    id_index = id_indexes[0]
    old = commands[id_index]
    new_size = (24 + len(install_name) + 1 + 7) & ~7
    new_command = (
        struct.pack(endian + "II", 0x0D, new_size)
        + struct.pack(endian + "I", 24)
        + old[12:24]
        + install_name
        + b"\0"
    )
    new_command = new_command.ljust(new_size, b"\0")
    commands[id_index] = new_command
    joined = b"".join(commands)
    if header_size + len(joined) > minimum:
        raise BuildError("Framework 主程序没有足够的 Load Command 空间")
    available = minimum - header_size
    out = bytearray(data)
    tail = bytes(data[header_size + sizeofcmds:header_size + available])
    if any(tail):
        raise BuildError("Framework 主程序 Load Command 之后存在非零数据，无法安全重写")
    out[header_size:header_size + available] = joined.ljust(available, b"\0")
    struct.pack_into(endian + "I", out, 20, len(joined))
    data[:] = out
    return slice_base + header_size + 20


def rewrite_framework_binary(binary: bytes) -> bytes:
    """Set the framework install name for every architecture slice."""
    if len(binary) < 8:
        raise BuildError("Framework 主程序格式无效")
    fat_magic = struct.unpack_from(">I", binary, 0)[0]
    out = bytearray(binary)
    if fat_magic in (0xCAFEBABE, 0xCAFEBABF):
        is_fat64 = fat_magic == 0xCAFEBABF
        count = struct.unpack_from(">I", binary, 4)[0]
        entry_size = 32 if is_fat64 else 20
        if count < 1 or 8 + count * entry_size > len(binary):
            raise BuildError("Framework FAT 头无效")
        for index in range(count):
            offset = 8 + index * entry_size
            if is_fat64:
                _, _, slice_offset, slice_size, _, _ = struct.unpack_from(">IIQQII", binary, offset)
            else:
                _, _, slice_offset, slice_size, _ = struct.unpack_from(">IIIII", binary, offset)
            if slice_offset + slice_size > len(binary):
                raise BuildError("Framework 主程序切片无效")
            slice_data = bytes(out[slice_offset:slice_offset + slice_size])
            patched = bytearray(slice_data)
            _rewrite_macho_slice(patched, slice_offset, 0)
            out[slice_offset:slice_offset + slice_size] = patched
        return bytes(out)
    _rewrite_macho_slice(out, 0, 0)
    return bytes(out)


def _read_auth_template_config(binary: bytes) -> tuple[str, str]:
    """Decode the two 96-byte XOR config slots used by AuthRuntimeConfig."""
    keys = bytes((0x5A, 0x3C, 0x7E, 0x91, 0xB2, 0xD4, 0xF0, 0x1B))
    import base64
    values: list[str] = []
    allowed = set(b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=_-")
    # Encoded slots are 128 ASCII bytes padded with '_', usually followed by NUL.
    for match in re.finditer(rb"[A-Za-z0-9+/=_-]{128,}", binary):
        candidate = match.group(0)
        if b"__ENCRYPTED" in candidate:
            continue
        max_shift = min(32, len(candidate) - 127)
        for shift in range(0, max_shift):
            chunk = binary[match.start() + shift:match.start() + shift + 128]
            if len(chunk) != 128:
                break
            try:
                decoded = base64.b64decode(chunk.rstrip(b"_"), validate=True)
            except Exception:
                continue
            if len(decoded) != 96:
                continue
            plain = bytes(decoded[i] ^ keys[i % len(keys)] for i in range(96))
            plain = plain.split(b"\x00", 1)[0]
            if plain and all(32 <= byte < 127 for byte in plain):
                text = plain.decode("ascii")
                if text not in values:
                    values.append(text)
    return values[0] if len(values) > 0 else "", values[1] if len(values) > 1 else ""


def build_framework(manifest: Manifest, output_dir: Path,
                     server_url: str = "", app_key: str = "") -> list[Path]:
    """Compile the current source and package ttfauthdy.framework.tar.gz."""
    package = _build_package(manifest)
    with tempfile.TemporaryDirectory(prefix="iosforge-framework-") as folder:
        extracted = Path(folder) / "package"
        dpkg_deb = command_path("dpkg-deb")
        run([dpkg_deb, "--extract", package, extracted])
        dylibs = sorted(extracted.rglob("*.dylib"))
        if not dylibs:
            raise BuildError(f"Theos package contains no .dylib: {package}")
        binary = dylibs[0].read_bytes()
        if not binary:
            raise BuildError(f"Framework 二进制为空：{dylibs[0].name}")

    expected_url = server_url.strip().rstrip("/")
    expected_key = app_key.strip()
    found_url, found_key = _read_auth_template_config(binary)
    if expected_url and found_url != expected_url:
        raise BuildError(
            f"Framework 运行时配置与当前授权服务器不一致：{found_url or '未找到'}"
        )
    if expected_key and found_key != expected_key:
        raise BuildError("Framework 运行时配置与当前应用的 App Key 不一致")

    rewritten = rewrite_framework_binary(binary)
    output_dir.mkdir(parents=True, exist_ok=True)
    archive = output_dir / FRAMEWORK_ARCHIVE
    import io
    import tarfile
    import time
    info_plist = (
        b'<?xml version="1.0" encoding="UTF-8"?>\n'
        b'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        b'"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        b'<plist version="1.0"><dict>\n'
        b'<key>CFBundleDevelopmentRegion</key><string>en</string>\n'
        b'<key>CFBundleExecutable</key><string>ttfauthdy</string>\n'
        b'<key>CFBundleIdentifier</key><string>com.iosforge.ttfauthdy</string>\n'
        b'<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>\n'
        b'<key>CFBundleName</key><string>ttfauthdy</string>\n'
        b'<key>CFBundlePackageType</key><string>FMWK</string>\n'
        b'<key>CFBundleShortVersionString</key><string>1.0</string>\n'
        b'<key>CFBundleVersion</key><string>1</string>\n'
        b'<key>MinimumOSVersion</key><string>12.0</string>\n'
        b'<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>\n'
        b'</dict></plist>\n'
    )
    now = int(time.time())
    with tarfile.open(archive, "w:gz", format=tarfile.USTAR_FORMAT) as handle:
        dir_info = tarfile.TarInfo(FRAMEWORK_BUNDLE)
        dir_info.type = tarfile.DIRTYPE
        dir_info.mode = 0o755
        dir_info.mtime = now
        handle.addfile(dir_info)
        exe_info = tarfile.TarInfo(f"{FRAMEWORK_BUNDLE}/{FRAMEWORK_EXECUTABLE}")
        exe_info.size = len(rewritten)
        exe_info.mode = 0o755
        exe_info.mtime = now
        handle.addfile(exe_info, io.BytesIO(rewritten))
        plist_info = tarfile.TarInfo(f"{FRAMEWORK_BUNDLE}/Info.plist")
        plist_info.size = len(info_plist)
        plist_info.mode = 0o644
        plist_info.mtime = now
        handle.addfile(plist_info, io.BytesIO(info_plist))
    result = _copy_outputs([archive], output_dir)
    print(
        f"Framework bundle ready: {FRAMEWORK_ARCHIVE} "
        f"(size={archive.stat().st_size}, binary={len(rewritten)})",
        flush=True,
    )
    return result
