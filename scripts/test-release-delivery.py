#!/usr/bin/env python3
"""Exercise delivery failures with signed fixtures and stubbed repository writes."""

import base64
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("delivery", Path(__file__).with_name("release-delivery.py"))
delivery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(delivery)

VERSION, BUILD = "1.2.3", "123"
TAG = f"v{VERSION}"
ZIP = f"Thermals-{VERSION}.zip"
TAP, SOURCE = "test/homebrew-thermals", "test/thermals"
REVISION = "1" * 40


class Remote:
    def __init__(self, package):
        self.package = package
        self.latest = TAG
        self.cask = delivery.cask("1.2.2", TAP, "old").encode()
        self.tag_sha = None
        self.source = None
        self.fail_on = None
        self.writes = []

    def write(self, step, change):
        self.writes.append(step)
        change()
        if self.fail_on == step:
            raise RuntimeError(f"Lost response after {step}")

    def git(self, *args):
        if args == ("rev-parse", "HEAD"):
            return REVISION
        if args == ("remote", "get-url", "origin"):
            return f"https://github.com/{SOURCE}"
        if args[:2] == ("ls-remote", "origin"):
            return f"{self.tag_sha}\trefs/tags/{TAG}\n" if self.tag_sha else ""
        if args == ("push", "origin", f"{REVISION}:refs/tags/{TAG}"):
            return self.write("tag", lambda: setattr(self, "tag_sha", REVISION))
        if args[0] == "tag":
            return "v1.2.2\n"
        raise AssertionError(args)

    def gh(self, *args, source=False, absent=None):
        repo = args[args.index("-R") + 1] if "-R" in args else TAP
        assert source == (repo == SOURCE), args
        if args[:2] == ("release", "view"):
            if repo == TAP:
                return json.dumps({"tagName": self.latest, "isDraft": False})
            return json.dumps(self.source) if self.source is not None else None
        if args[:2] == ("release", "download"):
            assert repo == TAP
            target = Path(args[args.index("--dir") + 1])
            for name in [ZIP, "appcast.xml"]:
                (target / name).write_bytes((self.package / name).read_bytes())
            return ""
        if args[0] == "api":
            if "PUT" not in args:
                return json.dumps({"content": base64.b64encode(self.cask).decode(), "sha": "old-blob"})
            assert "sha=old-blob" in args
            content = next(arg.removeprefix("content=") for arg in args if arg.startswith("content="))
            return self.write("cask", lambda: setattr(self, "cask", base64.b64decode(content)))
        if args[:2] == ("release", "create"):
            assert "--draft" in args and "--verify-tag" in args and self.tag_sha == REVISION
            return self.write("draft", lambda: setattr(self, "source", {"tagName": TAG, "isDraft": True, "assets": []}))
        if args[:2] == ("release", "upload"):
            assert "--clobber" not in args and self.source["isDraft"]
            archive = Path(args[3])
            asset = {"name": ZIP, "size": archive.stat().st_size, "digest": f"sha256:{delivery.sha256(archive)}"}
            return self.write("archive", lambda: self.source["assets"].append(asset))
        if args[:2] == ("release", "edit"):
            assert "--draft=false" in args and self.source["assets"]
            return self.write("publish", lambda: self.source.update(isDraft=False))
        raise AssertionError(args)


class ReleaseDeliveryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        prefix = subprocess.check_output(["brew", "--prefix", "openssl@3"], text=True).strip()
        cls.openssl = Path(prefix) / "bin/openssl"

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(self.root)
        self.private_key = self.root / "test-key.pem"
        subprocess.run([self.openssl, "genpkey", "-algorithm", "ED25519", "-out", self.private_key], check=True)
        public = subprocess.check_output([self.openssl, "pkey", "-in", self.private_key, "-pubout", "-outform", "DER"])
        key = base64.b64encode(public[-32:]).decode()
        (self.root / "project.yml").write_text(f"        SUPublicEDKey: {key}\n")
        (self.root / ZIP).write_bytes(b"the signed test archive")
        self.sign_feed(REVISION)

    def signature(self, path):
        signature = subprocess.check_output([self.openssl, "pkeyutl", "-sign", "-inkey", self.private_key, "-rawin", "-in", path])
        return base64.b64encode(signature).decode()

    def sign_feed(self, revision):
        archive = self.root / ZIP
        raw = self.root / "unsigned.xml"
        raw.write_text(f'''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><item><!-- Thermals source revision: {revision} -->
<sparkle:version>{BUILD}</sparkle:version><sparkle:shortVersionString>{VERSION}</sparkle:shortVersionString>
<enclosure url="https://github.com/{TAP}/releases/download/{TAG}/{ZIP}" length="{archive.stat().st_size}"
           sparkle:edSignature="{self.signature(archive)}"/>
</item></channel></rss>
''')
        trailer = f"<!-- sparkle-signatures:\nedSignature: {self.signature(raw)}\nlength: {raw.stat().st_size}\n-->\n"
        (self.root / "appcast.xml").write_bytes(raw.read_bytes() + trailer.encode())

    def deliver(self, remote):
        with patch.object(delivery, "git", remote.git), patch.object(delivery, "gh", remote.gh):
            delivery.deliver(VERSION, BUILD, TAP, SOURCE, REVISION)

    def test_retries_after_each_completed_write_without_repeating_it(self):
        steps = ["cask", "tag", "draft", "archive", "publish"]
        for step in steps:
            with self.subTest(step=step):
                remote = Remote(self.root)
                remote.fail_on = step
                with self.assertRaisesRegex(RuntimeError, f"Lost response after {step}"):
                    self.deliver(remote)
                remote.fail_on = None
                self.deliver(remote)
                self.deliver(remote)
                self.assertEqual(remote.writes, steps)
                self.assertEqual(remote.tag_sha, REVISION)
                self.assertFalse(remote.source["isDraft"])

    def test_refuses_stale_or_conflicting_remote_state_before_writing(self):
        for field, value, error in [
            ("latest", "v1.3.0", "latest published"),
            ("cask", delivery.cask("1.3.0", TAP, "new").encode(), "same or a newer"),
            ("tag_sha", "2" * 40, "different revision"),
        ]:
            with self.subTest(field=field):
                remote = Remote(self.root)
                setattr(remote, field, value)
                with self.assertRaisesRegex(ValueError, error):
                    self.deliver(remote)
                self.assertEqual(remote.writes, [])

    def test_refuses_a_conflicting_published_source_archive(self):
        remote = Remote(self.root)
        remote.tag_sha = REVISION
        remote.source = {"tagName": TAG, "isDraft": False, "assets": [
            {"name": ZIP, "size": (self.root / ZIP).stat().st_size, "digest": "sha256:wrong"},
        ]}
        with self.assertRaisesRegex(ValueError, "different checksum"):
            self.deliver(remote)
        self.assertEqual(remote.writes, [])

    def test_refuses_validly_signed_feed_for_a_different_revision(self):
        remote = Remote(self.root)
        self.sign_feed("2" * 40)
        with self.assertRaisesRegex(ValueError, "different or unknown source revision"):
            self.deliver(remote)
        self.assertEqual(remote.writes, [])

    def test_refuses_tampered_feed_or_archive(self):
        for name in ["appcast.xml", ZIP]:
            with self.subTest(name=name):
                remote = Remote(self.root)
                path = self.root / name
                original = path.read_bytes()
                path.write_bytes(b"X" + original[1:])
                try:
                    with self.assertRaisesRegex(RuntimeError, "pkeyutl failed"):
                        self.deliver(remote)
                finally:
                    path.write_bytes(original)
                self.assertEqual(remote.writes, [])


if __name__ == "__main__":
    unittest.main()
