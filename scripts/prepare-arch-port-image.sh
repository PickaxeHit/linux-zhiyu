#!/bin/bash
# Build a local OCI image from the signed Arch Port AArch64 bootstrap.
# stdout is reserved for provenance JSON; progress goes to stderr.
set -euo pipefail
engine=${1:?container engine}
selection=${2:-arch-port}
repo=https://arch-linux-repo.drzee.net/arch
base=$repo/tarballs/os/aarch64
key_url=$repo/extra/os/aarch64/public.key
key_id=0CF25682E6BA0751
work=$(mktemp -d)
root="$work/root"
mkdir -m700 "$work/gnupg"
mkdir "$root"
priv=()
if [[ $(id -u) != 0 ]]; then priv=(sudo); fi
cleanup() {
    gpgconf --homedir "$work/gnupg" --kill all || true
    "${priv[@]}" rm -rf "$work"
}
trap cleanup EXIT
expected=
if [[ $selection =~ ^arch-port:([0-9]{4}\.[0-9]{2}\.[0-9]{2}):([0-9a-f]{64})$ ]]; then
    date=${BASH_REMATCH[1]}
    expected=${BASH_REMATCH[2]}
elif [[ -n "${ARCH_PORT_BOOTSTRAP_DATE:-}" ]]; then
    date=$ARCH_PORT_BOOTSTRAP_DATE
else
    file=$(curl -fsSL --retry 3 "$base/" | grep -oE 'archlinux-bootstrap-[0-9]{4}\.[0-9]{2}\.[0-9]{2}-aarch64\.tar\.zst' | LC_ALL=C sort -u | tail -n1)
    date=${file#archlinux-bootstrap-}
    date=${date%-aarch64.tar.zst}
fi
[[ $date =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}$ ]]
file=archlinux-bootstrap-$date-aarch64.tar.zst
curl -fsSL --retry 3 "$key_url" -o "$work/key"
curl -fsSL --retry 3 "$base/$file" -o "$work/$file"
curl -fsSL --retry 3 "$base/$file.sig" -o "$work/$file.sig"
info=$(gpg --batch --homedir "$work/gnupg" --with-colons --show-keys "$work/key")
[[ $(awk -F: '$1=="pub" {n++} END {print n+0}' <<< "$info") == 1 ]]
fingerprint=$(awk -F: '$1=="fpr" {print $10; exit}' <<< "$info")
[[ $fingerprint =~ ^[[:xdigit:]]{40}$ && $fingerprint == *"$key_id" ]]
if [[ -n "${ARCH_PORT_KEY_FINGERPRINT:-}" ]]; then [[ $fingerprint == "${ARCH_PORT_KEY_FINGERPRINT^^}" ]]; fi
gpg --batch --homedir "$work/gnupg" --import "$work/key" >&2
gpg --batch --homedir "$work/gnupg" --verify "$work/$file.sig" "$work/$file" >&2
digest=$(sha256sum "$work/$file" | cut -d' ' -f1)
[[ -z "$expected" || $digest == "$expected" ]]
image=localhost/zhiyu-arch-port:$digest
if ! "$engine" image inspect "$image" >/dev/null 2>&1 || [[ ${CONTAINER_PULL:-missing} == always ]]; then
    "${priv[@]}" bsdtar -xpf "$work/$file" -C "$root" --numeric-owner --strip-components=1
    "${priv[@]}" install -Dm644 "$work/key" "$root/usr/share/zhiyu/arch-port.key"
    "${priv[@]}" sh -c 'printf "%s\n" "$1" > "$2/usr/share/zhiyu/arch-port.fingerprint"' _ "$fingerprint" "$root"
    "${priv[@]}" tar --numeric-owner -C "$root" -cf - . | "$engine" import --platform linux/arm64 - "$image" >&2
fi
python3 - "$date" "$digest" "$fingerprint" "$image" "$base/$file" <<'PY'
import json,sys
print(json.dumps(dict(zip(('date','sha256','fingerprint','image','url'),sys.argv[1:]))))
PY
