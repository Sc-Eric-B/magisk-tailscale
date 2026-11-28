# v3.1.1 routing recovery — 2026-11-28

## Confirmed device fault and manual repair

On Integrated v3.1.0, daemon-level Tailscale ping reached the NAS over DERP. Table 52 contained the NAS route via tailscale0, but neither IPv4 nor IPv6 policy rules referenced table 52. The system route lookup sent the NAS IP to the Wi-Fi gateway instead.

The user added priority 12500 destination-only rules for 100.64.0.0/10 and fd7a:115c:a1e0::/48, both looking up table 52. The same NAS route lookup then selected tailscale0/table 52; ordinary ping returned 3/3 packets, 0% loss. This confirms the immediate missing-policy-rule fault. It does not establish which component removed the rules, nor prove application TCP/UDP service access or IPv6 connectivity.

## Implementation and local validation

The manager now checks destination rules approximately every five seconds after DNS preference configuration succeeds. Rules are added only when table 52 has tailscale0 routes. Existing exact rules are preserved, conflicting priority rules are reported without replacement, and only current-boot owned exact selectors are removed by cleanup. No catch-all routing rule, default route or DNS change was added. Recovery is scoped to Tailscale prefixes, not arbitrary subnet/exit-node policy.

Full regression: 56 tests passed. After adding IPv6-specific coverage, all 8 route-guard tests passed (57 distinct tests validated across both runs). Tests use simulated kernel rule tables, not Android networking. Shell syntax, package layout, CRC and fixed binary hashes passed build checks.

Package: Tailscale-Integrated-v3.1.1-ts1.98.8-arm64.zip

SHA256: 94879fde2d26ea7e81f8a23e192aec8e2174d0b167dc21c9146e3f7c198d8dae

## Pending

Install/reboot of v3.1.1, automatic restoration after rule loss/network switching, application access with CMFA off/on, and real IPv6 traffic remain to be verified. The earlier WeChat image issue and CMFA reload failure are separate unresolved issues; this release does not claim to fix them.
