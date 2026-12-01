#!/usr/bin/env python3
"""Verify published tap assets and finish delivery for the same source revision."""

import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from xml.etree import ElementTree


SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"


def cask(version, repo, digest):
    return f'''cask "thermals" do
  version "{version}"
  sha256 "{digest}"

  url "https://github.com/{repo}/releases/download/v#{{version}}/Thermals-#{{version}}.zip"
  name "Thermals"
  desc "Menu bar temperature, CPU and memory monitor"
  homepage "https://github.com/{repo}"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  auto_updates true

  app "Thermals.app"

  uninstall quit: "com.radkode.thermals"

  zap trash: "~/Library/Preferences/com.radkode.thermals.plist"
end
'''


def run(*args, env=None, absent=None):
    result = subprocess.run(args, env=env, text=True, capture_output=True)
    if result.returncode:
        if absent and absent in result.stderr:
            return None
        raise RuntimeError(f"{args[0]} {args[1]} failed: {result.stderr.strip()}")
    return result.stdout


def git(*args):
    return run("git", *args)


def gh(*args, source=False, absent=None):
    env = None
    if source and os.environ.get("SOURCE_GH_TOKEN"):
        env = os.environ | {"GH_TOKEN": os.environ["SOURCE_GH_TOKEN"]}
    return run("gh", *args, env=env, absent=absent)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_package(directory, archive, version, build, tap, revision):
    public_key = re.findall(r"^\s+SUPublicEDKey: (\S+)$", Path("project.yml").read_text(), re.MULTILINE)
    require(len(public_key) == 1, "Expected exactly one Sparkle public key")
    key = base64.b64decode(public_key[0], validate=True)
    require(len(key) == 32, "Expected an Ed25519 public key")
    key_path = directory / "public.der"
    key_path.write_bytes(bytes.fromhex("302a300506032b6570032100") + key)
    openssl = Path(run("brew", "--prefix", "openssl@3").strip()) / "bin/openssl"
    signature_path = directory / "signature"

    def verify(path, signature):
        signature_path.write_bytes(base64.b64decode(signature, validate=True))
        run(str(openssl), "pkeyutl", "-verify", "-pubin", "-inkey", str(key_path), "-keyform", "DER",
            "-rawin", "-in", str(path), "-sigfile", str(signature_path))

    feed, marker, trailer = (directory / "appcast.xml").read_bytes().rpartition(b"<!-- sparkle-signatures:\n")
    signature = re.fullmatch(rb"edSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\s*", trailer)
    require(marker and signature and int(signature[2]) == len(feed), "Invalid Sparkle appcast signature trailer")
    signed_feed = directory / "signed-feed.xml"
    signed_feed.write_bytes(feed)
    verify(signed_feed, signature[1])
    revisions = re.findall(rb"<!-- Thermals source revision: ([a-f0-9]{40}) -->", feed)
    require(revisions == [revision.encode()], "Published appcast belongs to a different or unknown source revision")
    items = ElementTree.fromstring(feed).findall("./channel/item")
    require(len(items) == 1, "Expected one appcast item")
    item = items[0]
    require(item.findtext(SPARKLE + "version") == build and item.findtext(SPARKLE + "shortVersionString") == version,
            "Published appcast has different version metadata")
    enclosures = item.findall("enclosure")
    require(len(enclosures) == 1, "Expected one appcast enclosure")
    enclosure = enclosures[0]
    url = f"https://github.com/{tap}/releases/download/v{version}/{archive.name}"
    require(enclosure.get("url") == url and enclosure.get("length") == str(archive.stat().st_size),
            "Published appcast does not describe the downloaded archive")
    verify(archive, enclosure.get(SPARKLE + "edSignature", ""))
    return sha256(archive)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def release(repo, tag, *, source=False):
    details = gh("release", "view", tag, "-R", repo, "--json", "tagName,isDraft,assets",
                 source=source, absent="release not found")
    return json.loads(details) if details is not None else None


def check_source_asset(details, repo, tag, archive, digest, directory):
    assets = [asset for asset in details["assets"] if asset["name"] == archive.name]
    require(len(assets) <= 1, "Multiple source archives match the release")
    if not assets:
        require(details["isDraft"], "Published source release has no archive")
        return False
    asset = assets[0]
    require(asset.get("state", "uploaded") == "uploaded", "Incomplete source draft asset. Verify it before removing it.")
    require(asset["size"] == archive.stat().st_size, "Source release archive has a different size")
    if asset.get("digest"):
        require(asset["digest"] == f"sha256:{digest}", "Source release archive has a different checksum")
    else:
        with tempfile.TemporaryDirectory(dir=directory) as target:
            gh("release", "download", tag, "-R", repo, "--pattern", archive.name, "--dir", target, source=True)
            require(sha256(Path(target) / archive.name) == digest, "Source release archive has a different checksum")
    return True


def deliver(version, build, tap, source, revision):
    require(re.fullmatch(VERSION, version) and re.fullmatch(r"[0-9]+", build), "Invalid release version or build")
    require(re.fullmatch(r"[a-f0-9]{40}", revision) and git("rev-parse", "HEAD").strip() == revision,
            "Recovery must run at the original source revision")
    require(git("remote", "get-url", "origin").strip() in (f"https://github.com/{source}", f"https://github.com/{source}.git",
                                                           f"git@github.com:{source}.git"), "Origin does not match the source repository")
    tag = f"v{version}"
    latest = json.loads(gh("release", "view", "-R", tap, "--json", "tagName,isDraft"))
    require(latest["tagName"] == tag and not latest["isDraft"], "Recovery requires the latest published tap release")

    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        archive = directory / f"Thermals-{version}.zip"
        gh("release", "download", tag, "-R", tap, "--pattern", archive.name, "--pattern", "appcast.xml", "--dir", temporary)
        digest = verify_package(directory, archive, version, build, tap, revision)
        desired_cask = cask(version, tap, digest).encode()
        endpoint = f"repos/{tap}/contents/Casks/thermals.rb"
        existing = gh("api", endpoint, absent="HTTP 404")
        current = json.loads(existing) if existing is not None else None
        current_cask = base64.b64decode(current["content"]) if current else None
        if current_cask is not None and current_cask != desired_cask:
            cask_version = re.search(rb'^  version "(' + VERSION.encode() + rb')"$', current_cask, re.MULTILINE)
            require(cask_version and tuple(map(int, cask_version[1].split(b"."))) < tuple(map(int, version.split("."))),
                    "Existing cask has the same or a newer version with different contents")

        ref = f"refs/tags/{tag}"
        refs = dict((name, sha) for sha, name in (line.split() for line in git("ls-remote", "origin", ref, f"{ref}^{{}}").splitlines()))
        remote_revision = refs.get(f"{ref}^{{}}", refs.get(ref))
        require(remote_revision in (None, revision), "Existing source tag belongs to a different revision")
        details = release(source, tag, source=True)
        if details is not None:
            require(remote_revision == revision, "A source release exists without the expected source tag")
        has_asset = details is not None and check_source_asset(details, source, tag, archive, digest, directory)

        if current_cask != desired_cask:
            sha_argument = ["-f", f"sha={current['sha']}"] if current else []
            gh("api", "--method", "PUT", endpoint, "-f", f"message=thermals {version}",
               "-f", f"content={base64.b64encode(desired_cask).decode()}", *sha_argument)
        if remote_revision is None:
            git("push", "origin", f"{revision}:{ref}")
        if details is None:
            previous = git("tag", "--merged", revision, "--list", "v*", "--sort=-version:refname").splitlines()
            previous = next((item for item in previous if item != tag), None)
            notes_start = ["--notes-start-tag", previous] if previous else []
            gh("release", "create", tag, "-R", source, "--verify-tag", "--draft", "--title", f"Thermals {version}",
               "--notes", "Install with `brew install --cask radkode/thermals/thermals`, or download the signed and notarized zip below.",
               "--generate-notes", *notes_start, source=True)
        if not has_asset:
            gh("release", "upload", tag, str(archive), "-R", source, source=True)
            details = release(source, tag, source=True)
            require(details is not None and check_source_asset(details, source, tag, archive, digest, directory),
                    "Source release archive did not reach the draft")
        if details["isDraft"]:
            gh("release", "edit", tag, "-R", source, "--draft=false", source=True)
        details = release(source, tag, source=True)
        require(details is not None and not details["isDraft"], "Source release was not published")


if __name__ == "__main__":
    try:
        mode, *arguments = sys.argv[1:]
        if mode == "cask" and len(arguments) == 3:
            print(cask(*arguments), end="")
        elif mode == "finish" and len(arguments) == 5:
            deliver(*arguments)
        else:
            raise ValueError("Use cask VERSION TAP SHA256 or finish VERSION BUILD TAP SOURCE REVISION")
    except (OSError, ValueError, RuntimeError, ElementTree.ParseError) as error:
        sys.exit(f"Release delivery: {error}")
