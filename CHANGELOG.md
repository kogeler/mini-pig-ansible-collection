# Changelog

Changes of the `kogeler.mini_pig` collection, all roles, newest first. For
versions before 1.6.0 see the
[merged pull requests](https://github.com/kogeler/mini-pig-ansible-collection/pulls?q=is%3Apr+is%3Amerged).

## 1.6.0

### `iptables`

- Added `iptables_input_rules` and `iptables_output_rules`: ordered rules for
  connections to and from the host, with the same fields as
  `iptables_forward_rules`.
- Added rule fields: `action` (accept, drop, reject), `icmp_type`, `negate`,
  `state`, `match` (a condition in the syntax of the backend), `comment`,
  `log_prefix`. `protocol` takes any protocol, not only `tcp` and `udp`.
- Added `iptables_rules_log_limit`: how often a rule with `log_prefix` logs.
- Changed how the scoped iptables backend applies its rules: in one transaction
  per table instead of one by one. Until now every apply, including the one of
  the timer, opened closed ports for about 0.1 s. The resulting rules are the
  same, hosts need no preparation.
- Fixed: a rule iptables refuses no longer leaves the chains half filled. The
  play fails before the new rules reach the disk or the kernel.
- Fixed: a host moving from `iptables-persistent` is no longer open for some
  seconds between the removal of the old rules and the first apply.
- The `hashlimit` buckets of the ping limit now have the limit in their name
  (`icmp-req-10`).
