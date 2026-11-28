# WeChat public-account images — investigation 2026-10-24

## User observations

- Public-account images fail with CMFA stopped as well as running.
- Disabling the module and rebooting restores images.
- During a temporary test, stopping the v0.2.0 hosts worker restores images while leaving tailscaled running.
- After the 90-second test automatically restarts the same hosts worker, images remain normal, including another article. The failure has not been reproduced after restoration.

These observations associate the incident with module/network state, but do not establish that a particular hosts entry, IPv6, the daemon's routing, or the worker itself is the root cause. Worker stop also restores its managed CMFA entries and legacy DNS settings; it is not a pure single-variable hosts unmount. Do not claim an IPv6 or routing fix from this experiment.

## Device evidence

Actual installed versions are mdns15 `v2.0.0.1+ts1.98.8+mdns15` plus `tailscale-hosts v0.2.0`, not Integrated v3.1.0. There is one legacy tailscaled process. Selected preferences show CorpDNS=false, RouteAll=true, NetfilterMode=2, no exit node, BackendState=Running, no health errors. The accepted subnet is separate from the currently attached Wi-Fi subnet.

No old DNS interception candidates were observed in the selected OUTPUT/NAT rules. System hosts has no qpic/qlogo/weixin/qq.com match and is visible with system_file SELinux context in netd. At inspection time the public image domain resolves; IPv4 TLS succeeds (HTTP 400 at the CDN root is not a valid image-fetch test). The public article site's root returns HTTP 200. Route lookup for WeChat's UID to the observed CDN address uses Wi-Fi, not tailscale0. No matching SELinux denial was found in the small sampled log window; this does not rule out all policy errors.

After the test, ADB confirms the managed hosts marker is present and a NAS tailnet IP responds. No login state, global IPv6 toggle, DNS server, routing preference or unrelated firewall rule was changed by the diagnostic scripts. The bridge stop/start invokes its own documented cleanup/activation behavior.

## Reproduction and recovery tools

- `tools/wechat-network-check.sh`: read-only selected network/version diagnostics. Requires root and a verified jq copied alongside as `ts-check-jq`. Raw CLI output is temporary and private; the report only exports selected fields. Never reads tailscaled.state or WeChat data.
- `tools/wechat-hosts-window.sh`: scoped to the inspected v0.2.0 bridge, stops name synchronization for 90 seconds, keeps the daemon running, and requests automatic worker restoration through its standard ownership checks. Tailnet names can be unavailable during the window. User module disable/remove flags are respected.

Both scripts were pushed to the phone and parsed by its system shell. The user executed them in the existing root terminal without changing root hiding. No Integrated update or permanent network fix was installed during this investigation.

If the issue recurs, capture diagnostics while it is failing before restarting the bridge, changing CMFA, toggling network, or rebooting. Compare the same uncached public image/article before and after. A concrete failed public image URL and its HTTP/TLS/DNS result may be needed; root/shell HTTPS success cannot establish app-specific success. Current status is temporarily recovered, root cause unresolved.
