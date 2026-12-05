# Shared helpers. Source from zsh scripts.
# Select the runtime with DOCKER_CONTEXT (e.g. orbstack, tug) or DOCKER_HOST.
zmodload zsh/datetime

# timeit LABEL CMD...  prints "LABEL <seconds>" for one run of CMD (output discarded)
timeit() {
  local label=$1; shift
  local t0=$EPOCHREALTIME
  "$@" >/dev/null 2>&1
  local rc=$?
  printf "%s %.4f rc=%d\n" "$label" $(( EPOCHREALTIME - t0 )) $rc
}

# stats: reads numbers on stdin, prints n, median, min, max
stats() {
  sort -g | awk '{a[NR]=$1} END {m = (NR%2) ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2; printf "n=%d median=%.4f min=%.4f max=%.4f\n", NR, m, a[1], a[NR]}'
}
