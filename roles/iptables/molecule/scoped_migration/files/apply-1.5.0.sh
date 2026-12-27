#!/bin/bash
#
# Ansible managed
#
#
# Unified firewall apply. Reads the backend marker and re-applies the
# matching state idempotently; no-op when state is already correct.
# Called by mini-pig-firewall.service at apply time, on boot, and on the
# mini-pig-firewall.timer.
#
# Owns only role-scoped state: MPIG-* chains + jump anchors (iptables
# backend) or `mpig_*` tables (nftables backend). Foreign rules/chains
# in the same tables are never touched.

set -uo pipefail

marker=$(cat /var/lib/mini-pig-firewall-backend 2>/dev/null || true)

# Randomized SNAT (`mpig_randomized_snat` table) is owned by its own
# decoupled unit + timer (mpig-randomized-snat.service / .timer) and is
# never touched from here. See AGENTS.md "SNAT model".

case "$marker" in
    nftables)
        # /etc/nftables.conf carries the in-file `add table; delete table;
        # table {…}` idiom, so a bare `nft -f` is one atomic kernel
        # transaction — delete-then-create within a single commit. No
        # shell-level pre-delete needed (and Debian's stock
        # `ExecReload=/usr/sbin/nft -f /etc/nftables.conf` benefits from
        # the same atomicity). See AGENTS.md pitfall P4.
        /usr/sbin/nft -f /etc/nftables.conf
        exit 0
        ;;
    iptables-scoped)
        # Fall through to the iptables body below.
        ;;
    *)
        # Marker absent or unknown — nothing to re-assert.
        exit 0
        ;;
esac

# -- iptables backend body ---------------------------------------------------

set -e

IPT="/usr/sbin/iptables"
IP6T="/usr/sbin/ip6tables"

ensure_chain() {
    local cmd="$1"
    local table="$2"
    local chain="$3"

    "$cmd" -w -t "$table" -N "$chain" 2>/dev/null || true
    "$cmd" -w -t "$table" -F "$chain"
}

ensure_anchor() {
    local cmd="$1"
    local table="$2"
    local parent="$3"
    local target="$4"
    local comment="$5"

    "$cmd" -w -t "$table" -C "$parent" \
        -m comment --comment "$comment" \
        -j "$target" 2>/dev/null || \
    "$cmd" -w -t "$table" -A "$parent" \
        -m comment --comment "$comment" \
        -j "$target"
}

delete_anchor_if_present() {
    local cmd="$1"
    local table="$2"
    local parent="$3"
    local target="$4"
    local comment="$5"

    while "$cmd" -w -t "$table" -D "$parent" \
        -m comment --comment "$comment" \
        -j "$target" 2>/dev/null; do
        :
    done
}

ensure_chain "$IPT" filter MPIG-INPUT
ensure_chain "$IPT" filter MPIG-FORWARD
ensure_chain "$IPT" filter MPIG-OUTPUT
ensure_chain "$IPT" nat MPIG-PREROUTING
ensure_chain "$IPT" nat MPIG-POSTROUTING

ensure_chain "$IP6T" filter MPIG-INPUT
ensure_chain "$IP6T" filter MPIG-FORWARD
ensure_chain "$IP6T" filter MPIG-OUTPUT

ensure_anchor "$IPT" filter INPUT MPIG-INPUT "mini-pig firewall: INPUT"
ensure_anchor "$IPT" filter FORWARD MPIG-FORWARD "mini-pig firewall: FORWARD"
ensure_anchor "$IPT" filter OUTPUT MPIG-OUTPUT "mini-pig firewall: OUTPUT"
ensure_anchor "$IPT" nat PREROUTING MPIG-PREROUTING "mini-pig firewall: PREROUTING"
ensure_anchor "$IPT" nat POSTROUTING MPIG-POSTROUTING "mini-pig firewall: POSTROUTING"

ensure_anchor "$IP6T" filter INPUT MPIG-INPUT "mini-pig firewall: INPUT"
ensure_anchor "$IP6T" filter FORWARD MPIG-FORWARD "mini-pig firewall: FORWARD"
ensure_anchor "$IP6T" filter OUTPUT MPIG-OUTPUT "mini-pig firewall: OUTPUT"

# DOCKER-USER integration is conditional on docker.service being present.
if "$IPT" -w -t filter -L DOCKER-USER >/dev/null 2>&1; then
    delete_anchor_if_present "$IPT" filter DOCKER-USER MPIG-DOCKER-USER "mini-pig firewall: DOCKER-USER"
fi
# Drop orphaned MPIG-DOCKER-USER from a prior apply where Docker was
# installed and is now gone. `-F` first because `-X` refuses non-empty.
if "$IPT" -w -t filter -L MPIG-DOCKER-USER >/dev/null 2>&1; then
    "$IPT" -w -t filter -F MPIG-DOCKER-USER 2>/dev/null || true
    "$IPT" -w -t filter -X MPIG-DOCKER-USER 2>/dev/null || true
fi

"$IPT" -w -t filter -A MPIG-INPUT -i lo -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext0 -p icmp --icmp-type echo-request -m hashlimit --hashlimit-name icmp-req --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext0 -p icmp --icmp-type echo-request -j DROP
"$IPT" -w -t filter -A MPIG-INPUT -i ext1 -p icmp --icmp-type echo-request -m hashlimit --hashlimit-name icmp-req --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext1 -p icmp --icmp-type echo-request -j DROP
"$IPT" -w -t filter -A MPIG-INPUT -m state --state RELATED,ESTABLISHED -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -m state --state INVALID -j DROP
"$IPT" -w -t filter -A MPIG-INPUT -s 0.0.0.0/0 -i ext0 -p tcp -m tcp --dport 12345 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -s 192.0.2.0/24 -i ext0 -p tcp -m tcp --dport 12346 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext0 -p icmp --icmp-type echo-reply -m hashlimit --hashlimit-name icmp-rep --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext0 -p icmp -j DROP
"$IPT" -w -t filter -A MPIG-INPUT -i ext0 -p udp -m udp --sport 67:68 --dport 67:68 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext0 -m state --state NEW -j DROP
"$IPT" -w -t filter -A MPIG-INPUT -s 0.0.0.0/0 -i ext1 -p tcp -m tcp --dport 12345 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -s 192.0.2.0/24 -i ext1 -p tcp -m tcp --dport 12346 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext1 -p icmp --icmp-type echo-reply -m hashlimit --hashlimit-name icmp-rep --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext1 -p icmp -j DROP
"$IPT" -w -t filter -A MPIG-INPUT -i ext1 -p udp -m udp --sport 67:68 --dport 67:68 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-INPUT -i ext1 -m state --state NEW -j DROP

"$IPT" -w -t filter -A MPIG-FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
"$IPT" -w -t filter -A MPIG-FORWARD -m state --state INVALID -j DROP
"$IPT" -w -t filter -A MPIG-FORWARD -d 198.51.100.2 -i ext0 -p tcp -m tcp --dport 12345 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-FORWARD -i ext0 -o ext1 -s 192.0.2.0/24,203.0.113.0/24 -p tcp -m tcp --dport 14001:14004 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-FORWARD -i ext0 -m state --state NEW -j DROP
"$IPT" -w -t filter -A MPIG-FORWARD -i ext1 -m state --state NEW -j DROP

"$IPT" -w -t filter -A MPIG-OUTPUT -o lo -j ACCEPT
"$IPT" -w -t filter -A MPIG-OUTPUT -m state --state RELATED,ESTABLISHED -j ACCEPT
"$IPT" -w -t filter -A MPIG-OUTPUT -m state --state INVALID -j DROP
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext0 -p udp -m udp --sport 67:68 --dport 67:68 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext0 -d 10.0.0.0/8 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext0 -d 172.16.0.0/12 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext0 -d 192.168.0.0/16 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext0 -d 100.64.0.0/10 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext1 -p udp -m udp --sport 67:68 --dport 67:68 -m state --state NEW -j ACCEPT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext1 -d 10.0.0.0/8 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext1 -d 172.16.0.0/12 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext1 -d 192.168.0.0/16 -m state --state NEW -j REJECT
"$IPT" -w -t filter -A MPIG-OUTPUT -o ext1 -d 100.64.0.0/10 -m state --state NEW -j REJECT


"$IP6T" -w -t filter -A MPIG-INPUT -i lo -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 130 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 131 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 132 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 133 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 134 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 135 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 136 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 137 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -p ipv6-icmp -m icmp6 --icmpv6-type 143 -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext0 -p ipv6-icmp --icmpv6-type echo-request -m hashlimit --hashlimit-name icmpv6-req --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext0 -p ipv6-icmp --icmpv6-type echo-request -j DROP
"$IP6T" -w -t filter -A MPIG-INPUT -i ext1 -p ipv6-icmp --icmpv6-type echo-request -m hashlimit --hashlimit-name icmpv6-req --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext1 -p ipv6-icmp --icmpv6-type echo-request -j DROP
"$IP6T" -w -t filter -A MPIG-INPUT -m state --state RELATED,ESTABLISHED -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -m state --state INVALID -j DROP
"$IP6T" -w -t filter -A MPIG-INPUT -s ::/0 -i ext0 -p tcp -m tcp --dport 12345 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -s ::/0 -i ext0 -p tcp -m tcp --dport 12346 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext0 -p ipv6-icmp --icmpv6-type echo-reply -m hashlimit --hashlimit-name icmpv6-rep --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext0 -p ipv6-icmp -j DROP
"$IP6T" -w -t filter -A MPIG-INPUT -i ext0 -p udp -m udp --sport 547 --dport 546 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext0 -m state --state NEW -j DROP
"$IP6T" -w -t filter -A MPIG-INPUT -s ::/0 -i ext1 -p tcp -m tcp --dport 12345 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -s ::/0 -i ext1 -p tcp -m tcp --dport 12346 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext1 -p ipv6-icmp --icmpv6-type echo-reply -m hashlimit --hashlimit-name icmpv6-rep --hashlimit-mode srcip --hashlimit 10/minute -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext1 -p ipv6-icmp -j DROP
"$IP6T" -w -t filter -A MPIG-INPUT -i ext1 -p udp -m udp --sport 547 --dport 546 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-INPUT -i ext1 -m state --state NEW -j DROP

"$IP6T" -w -t filter -A MPIG-OUTPUT -o lo -j ACCEPT
"$IP6T" -w -t filter -A MPIG-OUTPUT -m state --state RELATED,ESTABLISHED -j ACCEPT
"$IP6T" -w -t filter -A MPIG-OUTPUT -m state --state INVALID -j DROP
"$IP6T" -w -t filter -A MPIG-OUTPUT -p udp -m udp --dport 547 -m limit --limit 10/min -j ACCEPT
"$IP6T" -w -t filter -A MPIG-OUTPUT -p udp -m udp --dport 547 -j DROP
"$IP6T" -w -t filter -A MPIG-OUTPUT -o ext0 -d fe80::/10 -m state --state NEW -j REJECT
"$IP6T" -w -t filter -A MPIG-OUTPUT -o ext0 -d fc00::/7 -m state --state NEW -j REJECT
"$IP6T" -w -t filter -A MPIG-OUTPUT -o ext1 -d fe80::/10 -m state --state NEW -j REJECT
"$IP6T" -w -t filter -A MPIG-OUTPUT -o ext1 -d fc00::/7 -m state --state NEW -j REJECT
"$IP6T" -w -t filter -A MPIG-FORWARD -m state --state RELATED,ESTABLISHED -j ACCEPT
"$IP6T" -w -t filter -A MPIG-FORWARD -m state --state INVALID -j DROP
"$IP6T" -w -t filter -A MPIG-FORWARD -i ext0 -o ext1 -s 2001:db8:a::/64 -p tcp -m tcp --dport 14001:14004 -m state --state NEW -j ACCEPT
"$IP6T" -w -t filter -A MPIG-FORWARD -i ext0 -m state --state NEW -j DROP
"$IP6T" -w -t filter -A MPIG-FORWARD -i ext1 -m state --state NEW -j DROP

"$IPT" -w -t nat -A MPIG-POSTROUTING -o ext0 -p udp -m udp --dport 51820 -j SNAT --to-source 192.0.2.11
"$IPT" -w -t nat -A MPIG-POSTROUTING -o ext0 -j MASQUERADE
"$IPT" -w -t nat -A MPIG-POSTROUTING -o ext1 -j MASQUERADE
"$IPT" -w -t nat -A MPIG-PREROUTING -i ext0 -p tcp -m tcp --dport 12347 -j DNAT --to-destination 198.51.100.2:12345
"$IPT" -w -t nat -A MPIG-POSTROUTING -d 198.51.100.2 -p tcp -m tcp --dport 12345 -j MASQUERADE

exit 0
