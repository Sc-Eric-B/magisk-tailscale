# Emit only names/addresses plus account identity; no peer keys/user profiles.
def dnsname:
  length > 0 and length <= 253 and
  (split(".") | all(test("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$")));
if type != "object" then error("expected status object") else . end |
if .BackendState == "NeedsLogin" or .BackendState == "Stopped" then error("AUTH_INVALID")
elif .BackendState != "Running" then error("daemon not Running") else . end |
(.MagicDNSSuffix // .CurrentTailnet.MagicDNSSuffix // "") as $suffix |
if ($suffix | ascii_downcase | dnsname) | not
then error("missing or invalid tailnet suffix") else . end |
([.Self, .Peer[]?] | map(
  select(.DNSName != null and .DNSName != "") |
  (.DNSName | ascii_downcase | rtrimstr(".")) as $name |
  if ($name | dnsname) | not
  then error("invalid node name") else . end |
  {name: $name, ips: [.TailscaleIPs[]? |
    select(test("^100\\.[0-9]+\\.[0-9]+\\.[0-9]+$") or
           test("^[fF][dD]7[aA]:115[cC]:[aA]1[eE]0:[0-9a-fA-F:]+$"))]} |
  select(.ips | length > 0)
) | sort_by(.name)) as $nodes |
if ($nodes | length) == 0 then error("empty node list") else . end |
if ($nodes | group_by(.name) | any(length > 1)) then error("duplicate FQDN") else . end |
if (.Self.ID // "") == "" then error("missing self identity") else . end |
{suffix: ($suffix | ascii_downcase), self: .Self.ID, nodes: $nodes}
