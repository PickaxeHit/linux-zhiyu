#!/usr/bin/env python3
"""Offline tests for the GitLab mirror's integrity and publication ordering."""
import gzip
import hashlib
import importlib.util
from pathlib import Path
from subprocess import CompletedProcess
import tempfile
import unittest
from unittest.mock import Mock, patch

spec = importlib.util.spec_from_file_location(
    "gitlab_mirror", Path(__file__).with_name("mirror-gitlab-packages.py")
)
mirror = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mirror)


class MirrorTests(unittest.TestCase):
    def test_narinfo_names_the_compressed_object_and_requires_signature(self):
        digest = hashlib.sha256(b"").digest()
        base32 = "0mdqa9w1p6cmli6976v4wi0sw9r4p5prkj7lzfd1877wk11c9c73"
        self.assertEqual(mirror.nix_base32(digest), base32)
        url = "https://github.com/PickaxeHit/linux-zhiyu-pkgs/releases/download/nix-cache-1-2/abc.nar.xz"
        body = f"URL: {url}\nFileHash: sha256:{base32}\nFileSize: 0\nSig: zhiyu-nix-cache:abc\n"
        fields, name, lines = mirror.narinfo(body.encode())
        self.assertEqual(fields["URL"], url)
        self.assertEqual(name, base32 + ".nar.xz")
        self.assertIn("Sig: zhiyu-nix-cache:abc", lines)
        with self.assertRaises(ValueError):
            mirror.narinfo(body.replace("github.com", "example.org").encode())
        with self.assertRaises(ValueError):
            mirror.narinfo(body.replace("Sig:", "Other:").encode())

    def test_gitlab_package_files_can_escape_directory_separators(self):
        registry = mirror.Registry("42", "unused")
        packages = [{"id": 1, "name": "repo-rpm", "version": "1"}]
        files = [{"id": 2, "file_name": "repodata%2Fprimary.xml.zst", "file_sha256": "abc"}]
        with patch.object(registry, "pages", side_effect=[packages, files]):
            self.assertEqual(registry.files("repo-rpm"), {"repodata/primary.xml.zst": "abc"})
        self.assertTrue(registry.url("repo-rpm", "repodata/primary.xml.zst")
                        .endswith("/repo-rpm/1/repodata/primary.xml.zst"))

    def test_retry_upload_after_502(self):
        registry = mirror.Registry("42", "unused")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "data"
            path.write_bytes(b"data")
            with patch.object(registry, "files", return_value={}) as files, \
                    patch.object(mirror, "sleep") as sleep, \
                    patch.object(mirror.subprocess, "run", side_effect=[
                        CompletedProcess([], 22, "502"), CompletedProcess([], 0, "201"),
                    ]) as run:
                self.assertEqual(registry.put("repo", "data", path, {}), mirror.checksum(path))
                self.assertEqual(run.call_count, 2)
                files.assert_called_once_with("repo")
                sleep.assert_called_once_with(1)

    def test_committed_upload_with_502_is_not_sent_again(self):
        registry = mirror.Registry("42", "unused")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "data"
            path.write_bytes(b"data")
            digest = mirror.checksum(path)
            with patch.object(registry, "files", return_value={"data": digest}), \
                    patch.object(mirror, "sleep") as sleep, \
                    patch.object(mirror.subprocess, "run", return_value=CompletedProcess([], 22, "502")) as run:
                self.assertEqual(registry.put("repo", "data", path, {}), digest)
                run.assert_called_once()
                sleep.assert_not_called()

    def test_forbidden_upload_is_not_retried(self):
        registry = mirror.Registry("42", "unused")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "data"
            path.write_bytes(b"data")
            with patch.object(registry, "files") as files, \
                    patch.object(mirror.subprocess, "run", return_value=CompletedProcess([], 22, "403")) as run:
                with self.assertRaisesRegex(ValueError, "HTTP 403"):
                    registry.put("repo", "data", path, {})
                run.assert_called_once()
                files.assert_not_called()

    def test_apt_suite_references_pool_files_and_immutable_indexes(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            package = "test_1+zhiyu_arm64.deb"
            (work / "Packages").write_text(f"Package: test\nFilename: ./{package}\n")
            (work / "Release").write_text("Suite: stable\nCodename: zhiyu\nSHA256:\n")
            files = mirror.apt_index(work, {package: None})
            directory = work / "dists/zhiyu/main/binary-arm64"
            index = (directory / "Packages").read_text()
            self.assertIn("Filename: pool/main/test_1_plus_zhiyu_arm64.deb", index)
            self.assertEqual(gzip.decompress((directory / "Packages.gz").read_bytes()).decode(), index)
            release = (work / "dists/zhiyu/Release").read_text()
            self.assertIn("Suite: zhiyu\n", release)
            self.assertIn("Acquire-By-Hash: yes\n", release)
            for name in ("Packages", "Packages.gz"):
                digest = mirror.checksum(directory / name)
                self.assertIn(f"{digest} ", release)
                self.assertEqual(files[f"dists/zhiyu/main/binary-arm64/by-hash/SHA256/{digest}"].read_bytes(),
                                 (directory / name).read_bytes())

    def test_failed_payload_verification_leaves_indexes_untouched(self):
        registry = Mock()
        registry.files.return_value = {}
        registry.verify.side_effect = ValueError("payload verification failed")
        package, indexes, _ = mirror.RELEASES["repo-apt"]
        assets = {name: {"id": i} for i, name in
                  enumerate(("test_1_arm64.deb", *indexes))}
        with tempfile.TemporaryDirectory() as tmp, \
                patch.object(mirror, "source_assets", return_value=assets), \
                patch.object(mirror, "github_file"):
            with self.assertRaisesRegex(ValueError, "payload verification failed"):
                mirror.mirror_distro(registry, "repo-apt", Path(tmp))
        self.assertEqual([(call.args[0], call.args[1])
                          for call in registry.put.call_args_list],
                         [(package, "pool/main/test_1_arm64.deb")])


if __name__ == "__main__":
    unittest.main()
