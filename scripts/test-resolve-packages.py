#!/usr/bin/env python3
"""Check the narrow Sparkle fallback with stubbed Xcode and network calls."""

import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("resolve-packages.sh").resolve()
VERSION = "2.10.0"
ZIP = "Sparkle-for-Swift-Package-Manager.zip"
CACHE_KEY = "https___github_com_sparkle_project_Sparkle_releases_download_2_10_0_Sparkle_for_Swift_Package_Manager_zip"
ARCHIVE = b"checked Sparkle fixture"


class ResolvePackagesTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.cache = self.root / "cache/artifacts" / CACHE_KEY
        self.calls = self.root / "calls"
        binaries = self.root / "bin"
        binaries.mkdir()
        (self.root / "project.yml").write_text(f"    exactVersion: {VERSION}\n")
        manifest = self.root / "build/SourcePackages/checkouts/Sparkle/Package.swift"
        manifest.parent.mkdir(parents=True)
        manifest.write_text(f'let tag = "{VERSION}"\nlet checksum = "{hashlib.sha256(ARCHIVE).hexdigest()}"\n')
        self.stub(binaries / "xcodebuild", f'''#!/usr/bin/env bash
echo xcodebuild >> calls
if [[ "$TEST_CASE" = normal || -f "cache/artifacts/{CACHE_KEY}" ]]; then exit 0; fi
if [[ "$TEST_CASE" = unrelated ]]; then echo 'unrelated resolution failure' >&2; exit 75; fi
echo "failed downloading 'https://github.com/sparkle-project/Sparkle/releases/download/{VERSION}/{ZIP}' which is required by binary target 'Sparkle': badResponseStatusCode(618)" >&2
exit 74
''')
        self.stub(binaries / "curl", f'''#!/usr/bin/env bash
echo curl >> calls
url="${{@: -1}}"
[[ "$url" == "https://github.com/sparkle-project/Sparkle/releases/download/{VERSION}/{ZIP}?thermals_download="* ]] || exit 50
printf '%s\n' "$url" >> urls
if [[ "$TEST_CASE" = unavailable || "$TEST_CASE" = retry && $(wc -l < urls) -eq 1 ]]; then
  echo 'curl: (22) HTTP 618' >&2
  exit 22
fi
while [[ "$1" != --output ]]; do shift; done
if [[ "$TEST_CASE" = checksum ]]; then printf 'wrong archive' > "$2"
else printf '%s' '{ARCHIVE.decode()}' > "$2"; fi
''')
        self.environment = os.environ | {"PATH": f"{binaries}:{os.environ['PATH']}"}

    @staticmethod
    def stub(path, contents):
        path.write_text(contents)
        path.chmod(0o755)

    def resolve(self, case):
        return subprocess.run(["bash", SCRIPT, "build", self.root / "cache"], cwd=self.root,
                              env=self.environment | {"TEST_CASE": case}, text=True, capture_output=True)

    def test_normal_resolution_does_not_download_another_archive(self):
        attempt = self.resolve("normal")
        self.assertEqual(attempt.returncode, 0, attempt.stderr)
        self.assertEqual(self.calls.read_text(), "xcodebuild\n")

    def test_unrelated_failures_preserve_the_status(self):
        attempt = self.resolve("unrelated")
        self.assertEqual(attempt.returncode, 75)
        self.assertIn("unrelated resolution failure", attempt.stderr)
        self.assertEqual(self.calls.read_text(), "xcodebuild\n")

    def test_only_verified_archive_reaches_the_cache_and_resolves(self):
        attempt = self.resolve("retry")
        self.assertEqual(attempt.returncode, 0, attempt.stdout + attempt.stderr)
        self.assertEqual(self.calls.read_text(), "xcodebuild\ncurl\ncurl\nxcodebuild\n")
        self.assertEqual(self.cache.read_bytes(), ARCHIVE)
        urls = (self.root / "urls").read_text().splitlines()
        self.assertEqual(len(set(urls)), 2)

    def test_checksum_failure_never_populates_the_cache_or_retries_xcode(self):
        attempt = self.resolve("checksum")
        self.assertNotEqual(attempt.returncode, 0)
        self.assertEqual(self.calls.read_text(), "xcodebuild\ncurl\n")
        self.assertEqual(list(self.cache.parent.iterdir()), [])

    def test_download_failure_stops_after_three_attempts(self):
        attempt = self.resolve("unavailable")
        self.assertNotEqual(attempt.returncode, 0)
        self.assertEqual(self.calls.read_text(), "xcodebuild\n" + "curl\n" * 3)
        urls = (self.root / "urls").read_text().splitlines()
        self.assertEqual(len(set(urls)), 3)
        self.assertEqual(list(self.cache.parent.iterdir()), [])

    def test_manifest_version_must_match_the_project_pin(self):
        (self.root / "project.yml").write_text("    exactVersion: 2.11.0\n")
        attempt = self.resolve("retry")
        self.assertEqual(attempt.returncode, 74)
        self.assertIn("Could not verify", attempt.stderr)
        self.assertEqual(self.calls.read_text(), "xcodebuild\n")


if __name__ == "__main__":
    unittest.main()
