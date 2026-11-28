# FQDNs always; short aliases only for uniquely named nodes in this tailnet.
. as $s |
($s.nodes | map(select(.name | endswith("." + $s.suffix))) |
  group_by(.name | split(".")[0]) |
  map(select(length == 1) | .[0].name) ) as $unique |
$s.nodes[] | .name as $name |
(if (($unique | index($name)) != null)
then [$name, ($name | split(".")[0])] else [$name] end) as $aliases |
.ips[] | "\(.) \($aliases | join(" "))"
