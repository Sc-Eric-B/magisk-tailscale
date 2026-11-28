# Inputs are root-protected files supplied with --slurpfile.
# Only managed hosts keys may change. All other override fields pass through.
$current[0] as $cur |
$desired[0] as $want |
($previous[0] // {
  schema: 1, managed: {}, original: {}, blocked: {},
  hostsKind: (if ($cur | has("hosts") | not) then "absent"
              elif $cur.hosts == null then "null" else "object" end)
}) as $old |
if ($cur | type) != "object" or
   ($cur.hosts != null and ($cur.hosts | type) != "object") or
   ($want | type) != "object" or any($want[]; type != "string") or
   $old.schema != 1 or ($old.managed | type) != "object" or
   ($old.original | type) != "object" or ($old.blocked | type) != "object"
then error("invalid CMFA override or ownership state") else . end |
{override: ($cur | .hosts = (.hosts // {})), state: $old} |
reduce ($old.managed | keys[]) as $key (.;
  if (.override.hosts | has($key)) and .override.hosts[$key] == $old.managed[$key] then
    if ($want | has($key)) then .
    else
      if .state.original[$key].present then
        .override.hosts[$key] = .state.original[$key].value
      else del(.override.hosts[$key]) end |
      del(.state.managed[$key], .state.original[$key])
    end
  else
    # An external edit wins, including an intentional deletion.
    .state.blocked[$key] = true |
    del(.state.managed[$key], .state.original[$key])
  end
) |
reduce ($want | keys[]) as $key (.;
  if .state.blocked[$key] then .
  elif (.state.managed | has($key)) then
    .override.hosts[$key] = $want[$key] | .state.managed[$key] = $want[$key]
  elif (.override.hosts | has($key)) and .override.hosts[$key] != $want[$key] then
    .state.blocked[$key] = true
  else
    .state.original[$key] = {
      present: (.override.hosts | has($key)), value: .override.hosts[$key]
    } |
    .override.hosts[$key] = $want[$key] | .state.managed[$key] = $want[$key]
  end
) |
if (.override.hosts | length) == 0 then
  if .state.hostsKind == "absent" then del(.override.hosts)
  elif .state.hostsKind == "null" then .override.hosts = null else . end
else . end |
. + {changed: (.override != $cur),
     managedCount: (.state.managed | length), blockedCount: (.state.blocked | length)}
