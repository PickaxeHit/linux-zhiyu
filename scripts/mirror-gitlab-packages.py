#!/usr/bin/env python3
"""Mirror published Zhiyu package repositories without rebuilding or signing."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import sleep
from urllib.parse import quote, unquote, urlencode, urlsplit

REPOSITORY = "PickaxeHit/linux-zhiyu-pkgs"
RELEASES = {
    "repo-apt": ("repo-apt", ("Packages", "Packages.gz", "Release"), ".deb"),
    "repo-pacman": ("repo-pacman", ("zhiyu.db", "zhiyu.files"), ".pkg.tar.zst"),
    "repodata": ("repo-rpm", ("repodata/repomd.xml",), ".rpm"),
    "repo-xbps": ("repo-xbps", ("aarch64-repodata",), ".xbps"),
}
NIX_ALPHABET = "0123456789abcdfghijklmnpqrsvwxyz"


def download(url, output=None, *, probe=False):
    options = ("--range", "0-0", "--max-filesize", "1048576") if probe else ()
    return subprocess.check_output((
        "curl", "--fail", "--silent", "--show-error", "--location",
        "--proto", "=https", "--proto-redir", "=https",
        "--retry", "3", "--connect-timeout", "15", "--max-time", "300",
        *options, "--output", str(output or "-"), url,
    ))


def gh_api(path, paginate=False):
    options = ("--paginate", "--slurp") if paginate else ()
    return json.loads(subprocess.check_output(("gh", "api", *options, path)))


def source_assets(tag):
    path = f"repos/{REPOSITORY}/releases"
    try:
        release = gh_api(f"{path}/tags/{tag}")
    except subprocess.CalledProcessError:
        # Distinguish an unpublished channel from a failed API request.
        releases = gh_api(path, paginate=True)
        if any(item["tag_name"] == tag for page in releases for item in page):
            raise
        return {}
    if release["draft"]:
        raise ValueError(f"Refusing to mirror a draft: {tag}")
    pages = gh_api(f"{path}/{release['id']}/assets?per_page=100", paginate=True)
    assets = {}
    for asset in (item for page in pages for item in page if item["state"] == "uploaded"):
        name = asset["name"]
        if Path(name).name != name or name in (".", "..") or name in assets:
            raise ValueError(f"{tag}: invalid or duplicate asset {name}")
        assets[name] = asset
    return assets


def checksum(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def github_file(asset, path):
    download(asset["browser_download_url"], path)
    digest = checksum(path)
    if path.stat().st_size != asset["size"] or (
        asset.get("digest") and asset["digest"] != f"sha256:{digest}"
    ):
        raise ValueError(f"GitHub asset checksum or size differs: {asset['name']}")
    return digest


class Registry:
    def __init__(self, project, token):
        self.api = f"https://gitlab.com/api/v4/projects/{project}/packages"
        self.token = token

    def url(self, package, name):
        return f"{self.api}/generic/{package}/1/{quote(name, safe='/')}"

    def pages(self, endpoint, **params):
        page = 1
        while True:
            url = f"{endpoint}?{urlencode(params | {'per_page': 100, 'page': page})}"
            items = json.loads(download(url))
            yield from items
            if len(items) < 100:
                return
            page += 1

    def files(self, package):
        result = {}
        for entry in self.pages(self.api, package_type="generic", package_name=package,
                                package_version="1"):
            if entry["name"] != package or entry["version"] != "1":
                continue
            for file in self.pages(f"{self.api}/{entry['id']}/package_files"):
                name = unquote(file["file_name"])
                if name not in result or result[name]["id"] < file["id"]:
                    result[name] = file
        return {name: file["file_sha256"] for name, file in result.items()}

    def put(self, package, name, path, current, *, mutable=False):
        digest = checksum(path)
        if current.get(name) == digest:
            return digest
        if name in current and not mutable:
            raise ValueError(f"Refusing to replace existing package contents: {package}/{name}")
        # Pass the token through stdin so it does not appear in argv or logs.
        config = f'header = "DEPLOY-TOKEN: {self.token}"\n'
        cmd = (
            "curl", "--config", "-", "--fail", "--silent", "--show-error",
            "--connect-timeout", "15", "--max-time", "300", "--output", "/dev/null",
            "--write-out", "%{http_code}", "--upload-file", str(path), self.url(package, name),
        )
        for delay in (1, 2, 4, None):
            result = subprocess.run(cmd, input=config, text=True, stdout=subprocess.PIPE)
            status = result.stdout
            if result.returncode == 0 and status == "201":
                return digest
            retryable = status in {"408", "429", "500", "502", "503", "504"} or (
                status.startswith("2") and result.returncode != 0
            ) or (status == "000" and result.returncode in {5, 6, 7, 18, 28, 52, 55, 56, 92})
            if retryable:
                # The server may have stored the file before its response failed.
                stored = self.files(package).get(name)
                if stored == digest:
                    return digest
                if stored is not None and not mutable:
                    raise ValueError(f"Refusing to replace existing package contents: {package}/{name}")
                if delay is not None:
                    print(f"Retrying GitLab upload for {package}/{name} after HTTP {status} "
                          f"(curl {result.returncode})", file=sys.stderr)
                    sleep(delay)
                    continue
            raise ValueError(f"GitLab upload failed for {package}/{name}: HTTP {status} (curl {result.returncode})")

    def verify(self, package, expected):
        # GitLab's package_files API can briefly lag behind a successful PUT.
        for delay in (1, 2, 4, 8, None):
            actual = self.files(package)
            mismatched = [
                name for name, digest in expected.items()
                if actual.get(name) != digest
            ]
            if not mismatched:
                return
            if delay is None:
                raise ValueError(f"GitLab checksum mismatch: {package}/{mismatched[0]}")
            sleep(delay)

    def check_public(self, package, names):
        for name in names:
            url = self.url(package, name)
            if not download(url, probe=True):
                raise ValueError(f"Empty GitLab download: {url}")


def apt_pool_file(name):
    # GitLab can reject a plus sign in a nested Generic Package filename.
    # Debian uses the index's Filename field and the package's own metadata.
    return "pool/main/" + name.replace("+", "_plus_")


def apt_index(work, packages):
    """Build the GitLab suite from the flat GitHub release index."""
    pool = {f"./{name}": apt_pool_file(name) for name in packages}
    seen = set()

    def pool_filename(match):
        filename = match[1]
        seen.add(filename)
        return f"Filename: {pool[filename]}"

    directory = work / "dists/zhiyu/main/binary-arm64"
    directory.mkdir(parents=True)
    index = re.sub(r"^Filename: (.+)$", pool_filename,
                   (work / "Packages").read_text(), flags=re.MULTILINE)
    if seen != pool.keys():
        raise ValueError("APT package index and release payload disagree")
    (directory / "Packages").write_text(index)
    (directory / "Packages.gz").write_bytes(gzip.compress(index.encode(), mtime=0))

    headers = (work / "Release").read_text().split("SHA256:", 1)[0]
    headers = headers.replace("Suite: stable\n", "Suite: zhiyu\n")
    lines = [headers.rstrip(), "Acquire-By-Hash: yes", "SHA256:"]
    suite = work / "dists/zhiyu"
    by_hash = directory / "by-hash/SHA256"
    by_hash.mkdir(parents=True)
    files = {}
    for path in sorted(directory.glob("Packages*")):
        digest = checksum(path)
        lines.append(f" {digest} {path.stat().st_size:8} {path.relative_to(suite)}")
        immutable = by_hash / digest
        immutable.hardlink_to(path)
        files[str(immutable.relative_to(work))] = immutable
        files[str(path.relative_to(work))] = path
    (suite / "Release").write_text("\n".join(lines) + "\n")
    return files


def mirror_distro(registry, tag, work):
    package, source_indexes, suffix = RELEASES[tag]
    assets = source_assets(tag)
    if not assets:
        print(f"{tag}: channel has no published assets")
        return
    packages = {name: asset for name, asset in assets.items() if name.endswith(suffix)}
    if not packages:
        raise ValueError(f"{tag}: no packages")
    source = {name: asset.get("digest") or asset["id"] for name, asset in assets.items()}
    native_apt = tag == "repo-apt"
    indexes = source_indexes
    if native_apt:
        source = {"assets": source, "layout": "dists-v2"}
        indexes = ("dists/zhiyu/Release",)
    source_path = work / "github-source.json"
    source_path.write_text(json.dumps(source, sort_keys=True) + "\n")
    current = registry.files(package)
    source_hash = checksum(source_path)
    if current.get(source_path.name) == source_hash:
        registry.check_public(package, indexes)
        print(f"{tag}: already synchronized")
        return

    payload = dict(packages)
    if tag == "repo-xbps":
        for name in packages:
            payload[f"{name}.sig2"] = assets[f"{name}.sig2"]
        for name in ("repo-public.pem", "manifest.json", "SHA256SUMS"):
            payload[name] = assets[name]
    if tag != "repodata":
        for name in source_indexes:
            if name not in assets:
                raise ValueError(f"{tag}: missing {name}")
    current_index = set(indexes)
    if native_apt and len({apt_pool_file(name) for name in packages}) != len(packages):
        raise ValueError("APT pool filenames collide")
    updates = {}
    for name, asset in payload.items():
        digest = (asset.get("digest") or "").removeprefix("sha256:")
        # Fedora needs a local copy of every RPM to regenerate relative metadata.
        destination = apt_pool_file(name) if native_apt else name
        if tag != "repodata" and digest and current.get(destination) == digest:
            updates[destination] = digest
            continue
        path = work / name
        github_file(asset, path)
        if tag == "repodata":
            timestamp = int(datetime.fromisoformat(asset["updated_at"]).timestamp())
            os.utime(path, (timestamp, timestamp))
        mutable = name not in packages and not name.endswith(".sig2")
        updates[destination] = registry.put(package, destination, path, current, mutable=mutable)
    if tag == "repodata":
        revision = max(int((work / name).stat().st_mtime) for name in packages)
        subprocess.run((
            "createrepo_c", "--error-exit-val", "--unique-md-filenames",
            "--set-timestamp-to-revision", "--revision", str(revision), str(work),
        ), check=True, stdout=subprocess.DEVNULL)
        for path in sorted((work / "repodata").iterdir()):
            name = f"repodata/{path.name}"
            if name not in current_index:
                updates[name] = registry.put(package, name, path, current)
    registry.verify(package, updates)
    if native_apt:
        for name in ("Packages", "Release"):
            github_file(assets[name], work / name)
        apt_files = {}
        for name, path in apt_index(work, packages).items():
            apt_files[name] = registry.put(package, name, path, current,
                                            mutable="/by-hash/" not in name)
        registry.verify(package, apt_files)
        registry.check_public(package, apt_files)
    for name in indexes:
        path = work / name
        if not native_apt and tag != "repodata":
            github_file(assets[name], path)
        updates[name] = registry.put(package, name, path, current, mutable=True)
    registry.verify(package, {name: updates[name] for name in indexes})
    sample = next(iter(packages))
    registry.check_public(package, (*indexes, apt_pool_file(sample) if native_apt else sample))
    registry.put(package, source_path.name, source_path, current, mutable=True)
    print(f"{tag}: synchronized {len(packages)} packages")


def narinfo(body):
    lines = body.decode().splitlines()
    fields = {key: value for line in lines if ": " in line
              for key, value in [line.split(": ", 1)]}
    if sum(line.startswith("URL: ") for line in lines) != 1 or not fields.get("Sig"):
        raise ValueError("Expected a signed narinfo with exactly one URL")
    source = urlsplit(fields["URL"])
    allowed = f"/{REPOSITORY}/releases/download/nix-cache-"
    digest = fields["FileHash"].removeprefix("sha256:")
    parts = source.path.removeprefix(allowed).split("/")
    if (source.scheme != "https" or source.netloc != "github.com" or
            not source.path.startswith(allowed) or len(parts) != 2 or
            not re.fullmatch(r"[0-9]+-[0-9]+", parts[0]) or
            not re.fullmatch(r"[a-z0-9]+\.nar(?:\.[a-z0-9]+)?", parts[1]) or
            not re.fullmatch(f"[{NIX_ALPHABET}]{{52}}", digest)):
        raise ValueError(f"Unexpected GitHub cache object URL or hash: {fields['URL']}")
    extension = parts[1].split(".", 1)[1]
    return fields, f"{digest}.{extension}", lines


def nix_base32(digest):
    number = int.from_bytes(digest, "little")
    return "".join(NIX_ALPHABET[(number >> bit) & 31]
                   for bit in range((len(digest) * 8 - 1) // 5 * 5, -1, -5))


def mirror_nix(registry, work):
    assets = source_assets("nix-cache-index")
    if not assets:
        print("Nix: cache has not been published")
        return
    objects, indexes = {}, {}

    def prepare_entry(item):
        name, asset = item
        path = work / name
        github_file(asset, path)
        fields, object_name, lines = narinfo(path.read_bytes())
        url = registry.url("nix-nar", object_name)
        path.write_text("\n".join(f"URL: {url}" if line.startswith("URL: ") else line
                                  for line in lines) + "\n")
        return name, path, object_name, fields

    entries = [(name, asset) for name, asset in sorted(assets.items())
               if re.fullmatch(r"[0-9a-z]{32}\.narinfo", name)]
    with ThreadPoolExecutor(max_workers=6) as pool:
        for name, path, object_name, fields in pool.map(prepare_entry, entries):
            objects[object_name] = (fields["URL"], int(fields["FileSize"]))
            indexes[name] = path
    if not indexes:
        raise ValueError("Published Nix index has no signed entries")

    current_objects = registry.files("nix-nar")

    def mirror_object(item):
        name, (url, size) = item
        old = current_objects.get(name)
        digest = name.partition(".")[0]
        if old and nix_base32(bytes.fromhex(old)) == digest:
            return name, old
        path = work / name
        download(url, path)
        actual = checksum(path)
        if path.stat().st_size != size or nix_base32(bytes.fromhex(actual)) != digest:
            raise ValueError(f"Compressed NAR integrity check failed: {name}")
        result = registry.put("nix-nar", name, path, current_objects)
        path.unlink()
        return name, result

    with ThreadPoolExecutor(max_workers=4) as pool:
        mirrored = dict(pool.map(mirror_object, objects.items()))
    registry.verify("nix-nar", mirrored)
    registry.check_public("nix-nar", (next(iter(mirrored)),))
    current = registry.files("nix-cache")
    config = work / "nix-cache-info"
    github_file(assets[config.name], config)
    published = {name: registry.put("nix-cache", name, path, current, mutable=True)
                 for name, path in sorted(indexes.items())}
    published[config.name] = registry.put("nix-cache", config.name, config, current, mutable=True)
    registry.verify("nix-cache", published)
    registry.check_public("nix-cache", (config.name, next(iter(indexes))))
    print(f"Nix: synchronized {len(indexes)} signed index entries and {len(objects)} NARs")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("channels", nargs="*", metavar="CHANNEL", default=None)
    args = parser.parse_args()
    project = os.environ["GITLAB_MIRROR_PROJECT_ID"]
    token = os.environ["GITLAB_MIRROR_DEPLOY_TOKEN"].strip()
    if not re.fullmatch(r"[0-9]+", project) or not re.fullmatch(r"[A-Za-z0-9_.-]+", token):
        parser.error("Invalid GitLab project ID or deploy token")
    channels = args.channels or [*RELEASES, "nix"]
    if set(channels) - {*RELEASES, "nix"}:
        parser.error("Unknown channel")
    target = Registry(project, token)
    for channel in dict.fromkeys(channels):
        with TemporaryDirectory(prefix="zhiyu-gitlab-mirror-") as temp:
            if channel == "nix":
                mirror_nix(target, Path(temp))
            else:
                mirror_distro(target, channel, Path(temp))


if __name__ == "__main__":
    try:
        main()
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"GitLab mirror: {error}")
