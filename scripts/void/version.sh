#!/bin/bash
# XBPS requires an integer revision. Keep the shared UTC build timestamp
# in the version, with a fixed revision for CI packages.
xbps_version() {
    local version revision
    version=$(printf '%s' "${1:?upstream version}" | tr -- '-+' '.p')
    revision=${PKG_REVISION:-1}
    if [[ $revision =~ ^[0-9]{8}\.[0-9]{6}$ ]]; then
        printf '%s.%s_1\n' "$version" "$revision"
    elif [[ $revision =~ ^[1-9][0-9]{0,9}$ ]] && ((10#$revision <= 2147483647)); then
        printf '%s_%s\n' "$version" "$revision"
    else
        echo 'XBPS revision must be a UTC YYYYMMDD.HHMMSS timestamp or a positive signed 32-bit integer' >&2
        return 1
    fi
}
