#!/bin/bash
# CPU of each tugd thread over a window, in % of one core, named from `sample`. usage: thread_cpu.sh [seconds]
pid=$(pgrep -f /Users/kratos/hehe/tug/build/tug/bin/tugd); window=${1:-30}
seconds() { awk -F'[:.]' '{ if (NF==3) print $1*60+$2+$3/100; else print $1*3600+$2*60+$3+$4/100 }' <<< "$1"; }
snap() {
  ps -M -p "$pid" | awk 'NR>1 { if ($1 ~ /^[0-9]+$/) print $5, $6; else print $7, $8 }' | while read -r s u; do
    echo "$(seconds "$s") $(seconds "$u")" | awk '{ print $1+$2 }'
  done
}
before=$(snap); sleep "$window"; after=$(snap)
names=$(sample "$pid" 1 2>/dev/null | grep -E '^ +[0-9]+ Thread_' | sed -E 's/^ +[0-9]+ Thread_[0-9]+:? *//; s/ +DispatchQueue.*//; s/^$/(unnamed)/')
paste <(echo "$before") <(echo "$after") <(echo "$names") | awk -v w="$window" -F'\t' '
  { d = ($2 - $1) / w * 100; total += d; if (d >= 0.05) printf "%6.2f%%  %s\n", d, $3 }
  END { printf "%6.2f%%  total\n", total }'
