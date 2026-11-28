# Existing hosts owns conflicting names; strip only the conflicting new aliases.
NR == FNR {
  sub(/\r$/, "")
  sub(/#.*/, "")
  for (i=2; i<=NF; i++) existing[tolower($i)]=1
  next
}
{
  sub(/\r$/, "")
  row=$1; count=0
  for (i=2; i<=NF; i++) if (!(tolower($i) in existing)) {
    row=row " " $i; count++
  }
  if (count) print row
}
