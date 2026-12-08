#!/bin/bash
# Footprint and guest used at points after the load, from load_run.sh output files.
# usage: summary.sh <file>...
for f in "$@"; do
  awk -v name="$(basename "$f" .txt)" '
    /tps =/ {tps=$4}
    /load done/ {for (i=1;i<=NF;i++) if ($i ~ /^footprint=/) done=substr($i,11)}
    /idle t=/ {t=substr($3,3)+0; for (i=1;i<=NF;i++) {if ($i ~ /^footprint=/) fp=substr($i,11); if ($i ~ /^used=/) u=substr($i,6)}
      if (t<=60) f60=fp; if (t<=120) {f120=fp}; if (t<=180) f180=fp; if (t<=240) f240=fp; last=fp; lu=u; lt=t}
    END {printf "%-22s tps %6.0f  done %5d  1min %5d  2min %5d  3min %5d  4min %5d  end(%ds) %5d used %d  2min-end %d\n", name, tps, done, f60, f120, f180, f240, lt, last, lu, f120-last}' "$f"
done
