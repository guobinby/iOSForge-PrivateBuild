from __future__ import annotations

import importlib.util
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile
import unittest
import zipfile
import zlib


SCRIPT = Path(__file__).resolve().parents[1] / ".github" / "scripts" / "ipa_inject.py"
SPEC = importlib.util.spec_from_file_location("ipa_inject", SCRIPT)
ipa_inject = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(ipa_inject)


def png_bytes(width: int, height: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + kind
            + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
        )

    row = b"\x00" + b"\x00\x00\x00" * width
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(row * height))
        + chunk(b"IEND", b"")
    )


def thin_macho_header() -> bytes:
    return struct.pack(
        "<IIIIIIII",
        0xFEEDFACF,
        0x0100000C,
        0,
        2,
        1,
        0,
        0,
        0,
    )


class IpaInjectTests(unittest.TestCase):
    def test_http_authorization_server_url_is_supported(self) -> None:
        self.assertEqual(
            ipa_inject.normalize_server_url("http://ios.m3a.cn/"),
            "http://ios.m3a.cn",
        )

    def test_patch_encrypted_auth_template(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            template = root / "AuthDylib_template.dylib"
            output = root / "AuthDylib.dylib"
            data = b"\xcf\xfa\xed\xfe"
            for prefix in (
                ipa_inject.URL_SLOT_PREFIX,
                ipa_inject.KEY_SLOT_PREFIX,
            ):
                data += prefix.encode("ascii")
                data += b"_" * (ipa_inject.CONFIG_SLOT_SIZE - len(prefix))
                data += b"\0"
            template.write_bytes(data)

            ipa_inject.patch_auth_template(
                template,
                output,
                "https://ios.m3a.cn/",
                "e62852785baeb8bae42080847ee40cfa",
            )

            patched = output.read_bytes()
            self.assertEqual(len(patched), len(data))
            self.assertNotIn(ipa_inject.URL_SLOT_PREFIX.encode("ascii"), patched)
            self.assertNotIn(ipa_inject.KEY_SLOT_PREFIX.encode("ascii"), patched)
            ipa_inject.verify_auth_config(
                output,
                "https://ios.m3a.cn",
                "e62852785baeb8bae42080847ee40cfa",
            )

    def test_patch_encrypted_auth_template_across_fat_slices(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            template = root / "AuthDylib_template.dylib"
            output = root / "AuthDylib.dylib"
            slot_block = b""
            for prefix in (
                ipa_inject.URL_SLOT_PREFIX,
                ipa_inject.KEY_SLOT_PREFIX,
            ):
                slot_block += prefix.encode("ascii")
                slot_block += b"_" * (ipa_inject.CONFIG_SLOT_SIZE - len(prefix))
                slot_block += b"\0"
            template.write_bytes(b"\xca\xfe\xba\xbe" + slot_block + slot_block)

            ipa_inject.patch_auth_template(
                template,
                output,
                "https://ios.m3a.cn/",
                "e62852785baeb8bae42080847ee40cfa",
            )

            patched = output.read_bytes()
            self.assertNotIn(ipa_inject.URL_SLOT_PREFIX.encode("ascii"), patched)
            self.assertNotIn(ipa_inject.KEY_SLOT_PREFIX.encode("ascii"), patched)
            self.assertEqual(patched.count(ipa_inject.encrypt_config("https://ios.m3a.cn").encode("ascii")), 2)
            self.assertEqual(
                patched.count(
                    ipa_inject.encrypt_config("e62852785baeb8bae42080847ee40cfa").encode("ascii")
                ),
                2,
            )

    def test_verify_auth_config_handles_adjacent_base64_bytes(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "AuthDylib.dylib"
            expected_url = "https://ios.m3a.cn"
            expected_key = "e62852785baeb8bae42080847ee40cfa"
            output.write_bytes(
                b"D"
                + ipa_inject.encrypt_config(expected_url).encode("ascii")
                + b"\0"
                + ipa_inject.encrypt_config(expected_key).encode("ascii")
                + b"\0"
            )

            ipa_inject.verify_auth_config(output, expected_url, expected_key)

    def test_bundle_metadata_and_icon(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app = root / "Demo.app"
            app.mkdir()
            info = {
                "CFBundleExecutable": "Demo",
                "CFBundleIdentifier": "com.example.old",
                "CFBundleShortVersionString": "1.0",
                "CFBundleVersion": "1",
                "CFBundleIconFiles": ["AppIcon60x60"],
            }
            (app / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            (app / "AppIcon60x60@2x.png").write_bytes(png_bytes(120, 120))
            source_icon = root / "icon.jpg"
            source_icon.write_bytes(b"fake-jpeg")
            sips = root / "sips"
            sips.write_bytes(b"fake executable")

            original_run = ipa_inject.subprocess_run

            def fake_run(command, capture=False):
                command = [str(item) for item in command]
                output = Path(command[command.index("--out") + 1])
                if "-z" in command:
                    offset = command.index("-z")
                    height = int(command[offset + 1])
                    width = int(command[offset + 2])
                else:
                    width = height = 512
                output.write_bytes(png_bytes(width, height))
                return subprocess.CompletedProcess(command, 0, "", "")

            ipa_inject.subprocess_run = fake_run
            try:
                result = ipa_inject.modify_bundle_metadata(
                    app,
                    bundle_id="com.example.new",
                    short_version="2.3.4",
                    build_number="230401",
                    icon=source_icon,
                    sips_path=sips,
                )
            finally:
                ipa_inject.subprocess_run = original_run

            updated = plistlib.loads((app / "Info.plist").read_bytes())
            self.assertEqual(updated["CFBundleIdentifier"], "com.example.new")
            self.assertEqual(updated["CFBundleShortVersionString"], "2.3.4")
            self.assertEqual(updated["CFBundleVersion"], "230401")
            self.assertEqual(ipa_inject.read_bundle_info(app), ("Demo", "com.example.new"))
            self.assertEqual(result["bundle_id"], "com.example.new")
            self.assertNotIn("CFBundleIconName", updated)
            for name, dimensions in ipa_inject.ICON_VARIANTS.items():
                self.assertIn(name, result["icons"])
                self.assertEqual(ipa_inject.png_dimensions(app / name), dimensions)
            self.assertEqual(
                ipa_inject.png_dimensions(app / "AppIcon60x60@2x.png"),
                (120, 120),
            )

    def test_default_dylib_name_and_packaged_ipa(self) -> None:
        dylib_name = "AuthDylib.dylib"
        self.assertEqual(ipa_inject.validate_dylib_name(dylib_name), dylib_name)
        self.assertEqual(
            ipa_inject.validate_dylib_name("libAuthDylib.dylib"),
            "libAuthDylib.dylib",
        )
        self.assertEqual(
            ipa_inject.validate_dylib_name("Soul最新.dylib"),
            "Soul最新.dylib",
        )
        self.assertEqual(
            ipa_inject.validate_dylib_name("授权插件.dylib"),
            "授权插件.dylib",
        )
        with self.assertRaises(ipa_inject.InjectionError):
            ipa_inject.validate_dylib_name("../AuthDylib.dylib")
        with self.assertRaises(ipa_inject.InjectionError):
            ipa_inject.validate_dylib_name(".hidden.dylib")
        with self.assertRaises(ipa_inject.InjectionError):
            ipa_inject.validate_dylib_name("AuthDylib")
        for value in (
            "Soul 最新.dylib",
            "Soul\n最新.dylib",
            "Soul\\最新.dylib",
            "Soul/最新.dylib",
            "😀.dylib",
            "a" * 65 + ".dylib",
        ):
            with self.assertRaises(ipa_inject.InjectionError):
                ipa_inject.validate_dylib_name(value)

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            payload = root / "Payload"
            app = payload / "Demo.app"
            frameworks = app / "Frameworks"
            frameworks.mkdir(parents=True)
            (app / "Info.plist").write_bytes(
                plistlib.dumps(
                    {
                        "CFBundleExecutable": "Demo",
                        "CFBundleIdentifier": "com.example.demo",
                    }
                )
            )
            (app / "Demo").write_bytes(b"\xcf\xfa\xed\xfe")
            (frameworks / dylib_name).write_bytes(b"\xcf\xfa\xed\xfe")
            output = root / "result.ipa"
            ipa_inject.package_ipa(payload, output)
            extracted = ipa_inject.verify_ipa(output, "Demo", dylib_name)
            self.assertEqual(extracted.name, "Demo.app")
            with zipfile.ZipFile(output) as archive:
                self.assertIn(f"Payload/Demo.app/Frameworks/{dylib_name}", archive.namelist())
                self.assertIn(
                    "Payload/Demo.app/Frameworks/AuthDylib.dylib",
                    archive.namelist(),
                )

    def test_default_dylib_load_path_is_inserted(self) -> None:
        dylib_name = "AuthDylib.dylib"
        expected_load_path = f"@executable_path/Frameworks/{dylib_name}"
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app = root / "Demo.app"
            app.mkdir()
            (app / "Info.plist").write_bytes(
                plistlib.dumps(
                    {
                        "CFBundleExecutable": "Demo",
                        "CFBundleIdentifier": "com.example.demo",
                    }
                )
            )
            header = thin_macho_header()
            executable_data = header
            (app / "Demo").write_bytes(executable_data)
            source_dylib = root / "AuthDylib.dylib"
            source_dylib.write_bytes(executable_data)
            insert_dylib = root / "insert_dylib"
            insert_dylib.write_bytes(b"fake")

            original_run = ipa_inject.subprocess_run
            original_read = ipa_inject.read_bundle_executable
            captured: list[list[str]] = []

            def fake_run(command, capture=False):
                values = [str(item) for item in command]
                captured.append(values)
                return subprocess.CompletedProcess(values, 0, "", "")

            ipa_inject.subprocess_run = fake_run
            ipa_inject.read_bundle_executable = lambda _path: "Demo"
            try:
                executable = ipa_inject.inject_executable(
                    app,
                    source_dylib,
                    insert_dylib,
                    dylib_name,
                )
            finally:
                ipa_inject.subprocess_run = original_run
                ipa_inject.read_bundle_executable = original_read

            self.assertTrue((app / "Frameworks" / dylib_name).is_file())
            self.assertTrue((app / "Frameworks" / "AuthDylib.dylib").is_file())
            self.assertEqual(executable.name, "Demo")
            self.assertIn(expected_load_path, captured[0])

    def test_framework_name_validation(self) -> None:
        self.assertEqual(
            ipa_inject.validate_framework_name("AuthDylib.framework"),
            "AuthDylib.framework",
        )
        for value in (
            "../AuthDylib.framework",
            "AuthDylib.dylib",
            "Auth Dylib.framework",
            ".framework",
        ):
            with self.assertRaises(ipa_inject.InjectionError):
                ipa_inject.validate_framework_name(value)

    def test_framework_load_path_and_bundle_are_created(self) -> None:
        framework_name = "AuthDylib.framework"
        expected_load_path = (
            f"@executable_path/Frameworks/{framework_name}/AuthDylib"
        )
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app = root / "Demo.app"
            app.mkdir()
            (app / "Info.plist").write_bytes(
                plistlib.dumps(
                    {
                        "CFBundleExecutable": "Demo",
                        "CFBundleIdentifier": "com.example.demo",
                    }
                )
            )
            executable_data = thin_macho_header()
            (app / "Demo").write_bytes(executable_data)
            source_framework = root / "AuthDylib.dylib"
            source_framework.write_bytes(executable_data)
            insert_dylib = root / "insert_dylib"
            insert_dylib.write_bytes(b"fake")

            original_run = ipa_inject.subprocess_run
            original_read = ipa_inject.read_bundle_executable
            captured: list[list[str]] = []

            def fake_run(command, capture=False):
                values = [str(item) for item in command]
                captured.append(values)
                return subprocess.CompletedProcess(values, 0, "", "")

            ipa_inject.subprocess_run = fake_run
            ipa_inject.read_bundle_executable = lambda _path: "Demo"
            try:
                executable = ipa_inject.inject_framework(
                    app,
                    source_framework,
                    insert_dylib,
                    framework_name,
                )
            finally:
                ipa_inject.subprocess_run = original_run
                ipa_inject.read_bundle_executable = original_read

            framework = app / "Frameworks" / framework_name
            self.assertTrue((framework / "AuthDylib").is_file())
            info = plistlib.loads((framework / "Info.plist").read_bytes())
            self.assertEqual(info["CFBundleExecutable"], "AuthDylib")
            self.assertEqual(info["CFBundlePackageType"], "FMWK")
            self.assertEqual(executable.name, "Demo")
            self.assertIn(expected_load_path, captured[0])

    def test_verify_ipa_requires_framework_executable_and_info_plist(self) -> None:
        framework_name = "AuthDylib.framework"
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            payload = root / "Payload"
            app = payload / "Demo.app"
            framework = app / "Frameworks" / framework_name
            framework.mkdir(parents=True)
            (app / "Info.plist").write_bytes(
                plistlib.dumps(
                    {
                        "CFBundleExecutable": "Demo",
                        "CFBundleIdentifier": "com.example.demo",
                    }
                )
            )
            (app / "Demo").write_bytes(thin_macho_header())
            (framework / "AuthDylib").write_bytes(thin_macho_header())
            (framework / "Info.plist").write_bytes(
                plistlib.dumps({"CFBundleExecutable": "AuthDylib"})
            )
            output = root / "result.ipa"
            ipa_inject.package_ipa(payload, output)

            extracted = ipa_inject.verify_ipa(
                output,
                "Demo",
                framework_name=framework_name,
            )
            self.assertEqual(extracted.name, "Demo.app")

            (framework / "Info.plist").unlink()
            missing_output = root / "missing.ipa"
            ipa_inject.package_ipa(payload, missing_output)
            with self.assertRaises(ipa_inject.InjectionError):
                ipa_inject.verify_ipa(
                    missing_output,
                    "Demo",
                    framework_name=framework_name,
                )


if __name__ == "__main__":
    unittest.main()
