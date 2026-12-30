#!/bin/sh
# Copyright (C) 2026 yrmuq
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

ROOT="$(CDPATH="" cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
unset ALLOWED_IP NFS_EXPORTS

out=$(NFS_DRY_RUN=1 NFS_EXPORTS='/storage a(rw)\n\n/storage/docker b(rw)' sh entrypoint.sh)
expected='/storage a(rw)
/storage/docker b(rw)'
if [ "$out" != "$expected" ]; then
    printf 'escaped newlines:\n%s\n' "$out" >&2
    exit 1
fi

out=$(NFS_DRY_RUN=1 NFS_EXPORTS='/storage a(rw)
/storage/media c(rw)' sh entrypoint.sh)
expected='/storage a(rw)
/storage/media c(rw)'
if [ "$out" != "$expected" ]; then
    printf 'real newlines:\n%s\n' "$out" >&2
    exit 1
fi

out=$(NFS_DRY_RUN=1 NFS_EXPORTS='/storage/my\040dir\c a(rw)\n/storage/t\test b(rw)' sh entrypoint.sh)
expected='/storage/my\040dir\c a(rw)
/storage/t\test b(rw)'
if [ "$out" != "$expected" ]; then
    printf 'literal backslashes:\n%s\n' "$out" >&2
    exit 1
fi

if NFS_DRY_RUN=1 NFS_EXPORTS='   ' sh entrypoint.sh >/dev/null 2>&1; then
    echo "blank exports should fail" >&2
    exit 1
fi

if NFS_DRY_RUN=1 NFS_EXPORTS='# only a comment' sh entrypoint.sh >/dev/null 2>&1; then
    echo "comment-only exports should fail" >&2
    exit 1
fi

if NFS_DRY_RUN=1 sh entrypoint.sh >/dev/null 2>&1; then
    echo "unset exports should fail" >&2
    exit 1
fi

reject() {
    if result=$(NFS_DRY_RUN=1 NFS_EXPORTS="$1" sh entrypoint.sh 2>&1); then
        echo "accepted invalid input: $1" >&2
        exit 1
    fi
    case "$result" in
        "$2:"*) ;;
        *) echo "expected $2, got $result" >&2; exit 1 ;;
    esac
}

reject garbage NFS021
reject '/storage' NFS021
reject '/storage a(bogus)' NFS021
reject '/storage a(rw)\n/archive b(rw,anonuid=test)' NFS021
reject '/storage 192.0.2.1 (rw)' NFS021
reject '/storage a(rw' NFS021
reject '/storage a(rw,)' NFS021
reject '/storage a(rw) -badopt' NFS021
reject '/storage a(reexport=typo)' NFS021
reject '/storage a(fsid=--------------------------------)' NFS021
reject '/storage a(fsid=01234567-89ab-cdef-0123-456789abcde)' NFS021
reject "/storage a(ro) \\" NFS021
for client in 192.0.2.1/99 192.0.2.256 192.0.2.1/ 192.0.2.0/255.0.255.0 \
    2001:db8::/129 2001::a::1 '[2001:db8::1]' ::ffff:192.0.2.256; do
    reject "/storage $client(rw)" NFS021
done

reject '/storage a(ro)\n\n\n/storage b(bogus)' NFS021
test "$result" = 'NFS021: Invalid export syntax or option at line 4.'
reject '/storage a(ro) \
  b(bogus)' NFS021
test "$result" = 'NFS021: Invalid export syntax or option at line 2.'

continued='"/storage/data #1" -sync 192.0.2.0/24(ro) \
  2001:db8::/64(rw) \
  *.example.org @group # comment'
out=$(NFS_DRY_RUN=1 NFS_EXPORTS="$continued" sh entrypoint.sh)
test "$out" = "$continued"
NFS_DRY_RUN=1 NFS_EXPORTS='/storage\
  192.0.2.0/255.255.255.0(ro,fsid=01234567-89ab-cdef-0123-456789abcdef)
/archive ::ffff:192.0.2.1(rw,fsid=0123456789abcdef0123456789abcdef)
/logs 2001:db8::1/128(reexport=auto-fsidnum)
/media 192.0.2.1/32(reexport=predefined-fsidnum)' sh entrypoint.sh >/dev/null

for ip in '' '192.0.2.1 ' '192.0.2.1 (rw)' '192.0.2.256' '192.0.2' '1.2.3.04' ':::' '*' '10.0.0.0/8' 'bad
address'; do
    export ALLOWED_IP="$ip"
    reject '/storage a(rw)' NFS013
done
for ip in 127.0.0.1 192.0.2.10 ::1 2001:db8::1; do
    ALLOWED_IP="$ip" NFS_DRY_RUN=1 NFS_EXPORTS="/storage $ip(rw,async,fsid=0)" sh entrypoint.sh >/dev/null
done
unset ALLOWED_IP
NFS_DRY_RUN=1 NFS_EXPORTS='# shared
"/storage/a b" -sync 192.0.2.1(rw) 192.0.2.2(ro) # comment' sh entrypoint.sh >/dev/null
