# SPDX-License-Identifier: GPL-3.0-or-later
# Syntax check for dry runs. Only exportfs can verify host paths and kernel support.
function ipv4(s, mask,    parts, i) {
    if (split(s, parts, "[.]") != 4) return 0
    for (i = 1; i <= 4; i++) {
        if (parts[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || parts[i] > 255) return 0
        if (!mask) continue
        if (parts[i] !~ /^(255|254|252|248|240|224|192|128|0)$/) return 0
        if (i > 1 && parts[i-1] != 255 && parts[i] != 0) return 0
    }
    return 1
}

function ipv6(s,    tail, compressed, parts, n, i) {
    if (s ~ /:::|^:[^:]|[^:]:$/) return 0
    if (s ~ /[.]/) {
        tail = s
        sub(/^.*:/, "", tail)
        if (!ipv4(tail)) return 0
        sub(/[^:]+$/, "0:0", s)
    }
    compressed = sub(/::/, ":", s)
    if (s ~ /::/) return 0
    sub(/^:/, "", s)
    sub(/:$/, "", s)
    n = split(s, parts, ":")
    for (i = 1; i <= n; i++)
        if (length(parts[i]) > 4 || parts[i] !~ /^[[:xdigit:]]+$/) return 0
    return compressed ? n < 8 : n == 8
}

function client(s,    addr, count, v6) {
    if (s ~ /^gss\/krb5[ip]?$/) return 1
    count = split(s, addr, "/")
    v6 = index(addr[1], ":")
    # Leave hostname, wildcard and netgroup resolution to exportfs.
    if (!v6 && count == 1 && s !~ /^[0-9.]+$/) return 1
    if (v6 ? !ipv6(addr[1]) : !ipv4(addr[1])) return 0
    if (count == 1) return 1
    if (count != 2) return 0
    if (!v6 && addr[2] ~ /[.]/) return ipv4(addr[2], 1)
    return addr[2] ~ /^[0-9]+$/ && addr[2] <= (v6 ? 128 : 32)
}

function option(s) {
    if (s ~ /^(ro|rw|secure|insecure|sync|async|nordirplus|security_label|nohide|hide|crossmnt|nocrossmnt|mp|mountpoint)$/) return 1
    if (s ~ /^(no_)?(wdelay|root_squash|all_squash|subtree_check|auth_nlm|acl|pnfs)$/) return 1
    if (s ~ /^(secure_locks|insecure_locks)$/) return 1
    if (s ~ /^(anonuid|anongid)=[0-9]+$/) return 1
    if (s ~ /^fsid=(root|[0-9]+|0x[0-9a-fA-F]+)$/) return 1
    if (sub(/^fsid=/, "", s)) {
        gsub(/[[:punct:]]/, "", s)
        return length(s) == 32 && s ~ /^[[:xdigit:]]+$/
    }
    if (s ~ /^reexport=(auto-fsidnum|predefined-fsidnum)$/) return 1
    if (s ~ /^sec=(sys|none|krb5[ip]?)(:(sys|none|krb5[ip]?))*$/) return 1
    if (s ~ /^xprtsec=(none|tls|mtls)(:(none|tls|mtls))*$/) return 1
    return s ~ /^(mountpoint|mp|refer|replicas|fsloc|squash_uids|squash_gids)=.+$/
}
function invalid() {
    continued = 0
    print "NFS021: Invalid export syntax or option at line " NR "." > "/dev/stderr"
    exit 1
}
{
    if (!NF) next
    if (!continued && $0 ~ /^[[:space:]]*#/) next
    first = !continued
    continued = sub(/\\$/, " ")
    if (first) {
        if (!sub(/^[[:space:]]*("[/][^"]*"|[/][^[:space:]]*)[[:space:]]+/, "")) invalid()
        clients = 0
    }
    # The quoted directory may itself contain a space followed by a hash.
    if (sub(/(^|[[:space:]])#.*/, "")) continued = 0
    for (i = 1; i <= NF; i++) {
        token = $i
        if (token ~ /^-/) {
            opts = substr(token, 2)
            if (!length(opts)) invalid()
        } else {
            if (token !~ /^[^()]+([(][^()]*[)])?$/) invalid()
            name = token
            sub(/[(].*$/, "", name)
            if (!client(name)) invalid()
            clients++
            if (!sub(/^[^(]*[(]/, "", token)) continue
            opts = substr(token, 1, length(token)-1)
        }
        n = split(opts, list, ",")
        for (j = 1; j <= n; j++) if (!option(list[j])) invalid()
    }
    if (!continued && !clients) invalid()
}
END {
    if (continued) invalid()
}
