# Input: generated entries.merged as a raw slurped string.
# CMFA's override UI model accepts one address string per name. Prefer IPv4
# there, while retaining both families in the independent system hosts.
split("\n") |
map(gsub("\r"; "") | select(length > 0) | split(" ") as $f |
    $f[1:][] | {key: ., value: $f[0]}) |
group_by(.key) |
map({key: .[0].key,
     value: (map(.value) | unique | sort_by(if startswith("100.") then 0 else 1 end) | .[0])}) |
from_entries
