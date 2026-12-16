# SPDX-License-Identifier: GPL-3.0-or-later
# Syntax check for dry runs. Only exportfs can verify host paths and kernel support.
function option(s) {
    if (s ~ /^(ro|rw|secure|insecure|sync|async|nordirplus|security_label|nohide|hide|crossmnt|nocrossmnt|mp|mountpoint)$/) return 1
    if (s ~ /^(no_)?(wdelay|root_squash|all_squash|subtree_check|auth_nlm|acl|pnfs)$/) return 1
    if (s ~ /^(secure_locks|insecure_locks)$/) return 1
    if (s ~ /^(anonuid|anongid)=[0-9]+$/) return 1
    if (s ~ /^fsid=(root|[0-9]+|0x[0-9a-fA-F]+)$/) return 1
    if (s ~ /^fsid=[0-9a-fA-F-]+$/ && (length(s) == 37 || length(s) == 41)) return 1
    if (s ~ /^sec=(sys|none|krb5[ip]?)(:(sys|none|krb5[ip]?))*$/) return 1
    if (s ~ /^xprtsec=(none|tls|mtls)(:(none|tls|mtls))*$/) return 1
    return s ~ /^(mountpoint|mp|refer|replicas|fsloc|squash_uids|squash_gids|reexport)=.+$/
}
function invalid() {
    print "NFS021: Invalid export syntax or option at line " NR "." > "/dev/stderr"
    exit 1
}
{
    sub(/(^|[[:space:]])#.*/, "")
    if (!NF) next
    if (!sub(/^[[:space:]]*("[/][^"]*"|[/][^[:space:]]*)[[:space:]]+/, "") || !NF) invalid()
    clients = 0
    for (i = 1; i <= NF; i++) {
        token = $i
        if (i == 1 && token ~ /^-./) {
            opts = substr(token, 2)
        } else {
            if (token !~ /^[^()]+([(][^()]*[)])?$/) invalid()
            clients++
            if (!sub(/^[^(]*[(]/, "", token)) continue
            opts = substr(token, 1, length(token)-1)
        }
        n = split(opts, list, ",")
        for (j = 1; j <= n; j++) if (!option(list[j])) invalid()
    }
    if (!clients) invalid()
}
