from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MODULE_PATH = ROOT / ".github/scripts/sync_upstream.py"
SPEC = importlib.util.spec_from_file_location("sync_upstream", MODULE_PATH)
sync_upstream = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(sync_upstream)


class SyncUpstreamTests(unittest.TestCase):
    def manifest(self, files: dict[str, str], upstream_commit: str = "a" * 40) -> dict:
        return {
            "version": 1,
            "upstream": sync_upstream.UPSTREAM,
            "profile": "build-only",
            "upstream_commit": upstream_commit,
            "files": files,
        }

    def test_plan_merges_local_workflow_customization_with_upstream_change(self) -> None:
        path = ".github/workflows/build.yml"
        base = (
            "name: Build\n"
            "on:\n"
            "  workflow_dispatch:\n"
            "concurrency:\n"
            "  group: build\n"
            "jobs:\n"
            "  build:\n"
            "    steps:\n"
            "      - run: echo base\n"
        ).encode()
        ours = base.replace(
            b"  workflow_dispatch:\n",
            b"  workflow_dispatch:\n"
            b"    inputs:\n"
            b"      app_key:\n"
            b"        type: string\n",
        ).replace(
            b"  group: build\n",
            b"  group: build\n  cancel-in-progress: false\n",
        )
        theirs = base.replace(
            b"  workflow_dispatch:\n",
            b"  push:\n    branches: [main]\n  workflow_dispatch:\n",
        ).replace(
            b"      - run: echo base\n",
            b"      - run: echo base\n      - run: echo upstream\n",
        )

        installed = self.manifest({path: sync_upstream.digest(base)})
        release = self.manifest({path: sync_upstream.digest(theirs)})
        changes, manifest = sync_upstream.plan(
            installed,
            release,
            {path: ours},
            {path: theirs},
            workflows=True,
            base_contents={path: base},
        )

        merged = changes[path]
        self.assertIn(b"app_key", merged)
        self.assertIn(b"cancel-in-progress: false", merged)
        self.assertIn(b"push:", merged)
        self.assertIn(b"echo upstream", merged)
        self.assertEqual(manifest["files"][path], sync_upstream.digest(theirs))

    def test_plan_stops_when_local_and_upstream_change_the_same_lines(self) -> None:
        path = ".github/workflows/build.yml"
        base = b"value: base\n"
        ours = b"value: ours\n"
        theirs = b"value: theirs\n"
        installed = self.manifest({path: sync_upstream.digest(base)})
        release = self.manifest({path: sync_upstream.digest(theirs)})

        with self.assertRaisesRegex(RuntimeError, "conflicts with local edits"):
            sync_upstream.plan(
                installed,
                release,
                {path: ours},
                {path: theirs},
                workflows=True,
                base_contents={path: base},
            )

    def test_plan_keeps_local_edit_when_upstream_file_is_unchanged(self) -> None:
        path = ".github/workflows/build.yml"
        base = b"value: base\n"
        ours = b"value: local customization\n"
        installed = self.manifest({path: sync_upstream.digest(base)})
        release = self.manifest({path: sync_upstream.digest(base)})

        changes, manifest = sync_upstream.plan(
            installed,
            release,
            {path: ours},
            {path: base},
            workflows=True,
            base_contents={path: base},
        )

        self.assertEqual(changes, {})
        self.assertEqual(manifest["files"][path], sync_upstream.digest(base))

    def test_manifest_rejects_invalid_upstream_commit(self) -> None:
        with self.assertRaisesRegex(RuntimeError, "invalid upstream commit"):
            sync_upstream.validate(
                {
                    "version": 1,
                    "upstream": sync_upstream.UPSTREAM,
                    "upstream_commit": "not-a-sha",
                    "files": {".github/workflows/build.yml": "a" * 64},
                }
            )


if __name__ == "__main__":
    unittest.main()
