#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-perf2] ./written_pages.sh [files] [rounds]   The guest keeps the pages a container
# wrote to a bind mount. Checks that what the container then reads is what is on the Mac: after random
# writes, appends, sparse writes and truncates, and after the Mac changes a file the container has just
# written (same size, longer, shorter, replaced), which the container must see within 1 s.
source ${0:A:h}/tug.sh
zmodload zsh/datetime
files=${1:-300}; rounds=${2:-3}
work=$tug_root/bench/tmp/written
failures=0
verdict() { if [[ $2 == 1 ]]; then echo "PASS  $1  $3"; else echo "FAIL  $1  $3"; (( failures++ )); fi }

rm -rf $work; mkdir -p $work
docker rm -f tugbench-written >/dev/null 2>&1
docker run -d --name tugbench-written -v $work:/w -v ${0:A:h}/written:/tools:ro node:24 sleep infinity >/dev/null
gx() { docker exec tugbench-written sh -c "$1" }

for round in $(seq 1 $rounds); do
  seen=$(gx "python3 /tools/patterns.py $round $files")
  wrong=0
  print -r -- $seen | while read -r name sum size; do
    [[ $(shasum -a 256 $work/$name | cut -d' ' -f1) == $sum && $(stat -f %z $work/$name) == $size ]] || (( wrong++ ))
  done
  verdict "round $round: container reads back what the Mac holds" $(( wrong == 0 )) "$files files, $wrong differ"
done

# until_seen NAME CONDITION   Passes when the container meets the condition within 1 s of now.
until_seen() {
  local t0=$EPOCHREALTIME
  while (( EPOCHREALTIME - t0 < 3 )); do
    if gx "$2" >/dev/null 2>&1; then
      local took=$(( EPOCHREALTIME - t0 ))
      verdict "$1" $(( took < 1.0 )) "seen after $(printf %.3f $took) s"
      return
    fi
  done
  verdict "$1" 0 "not seen in 3 s"
}
tries=20; stale=0
for i in $(seq 1 $tries); do
  gx "printf 'written by the container %02d' $i > /w/m$i; cat /w/m$i >/dev/null"
  printf 'changed on the Mac here %02d' $i > $work/m$i
  [[ $(gx "cat /w/m$i") == "changed on the Mac here $(printf %02d $i)" ]] || { sleep 1; [[ $(gx "cat /w/m$i") == "changed on the Mac here $(printf %02d $i)" ]] || (( stale++ )) }
done
verdict "same-size Mac edit right after a container write" $(( stale == 0 )) "$(( tries - stale )) of $tries seen within 1 s"

gx "head -c 5000 /dev/urandom > /w/a; cat /w/a >/dev/null"
print -n tail >> $work/a
until_seen "Mac append to a file the container wrote" '[ "$(tail -c 4 /w/a)" = tail ] && [ $(stat -c %s /w/a) = 5004 ]'
gx "head -c 5000 /dev/urandom > /w/s; cat /w/s >/dev/null"
print -n short > $work/s
until_seen "Mac truncate and rewrite of a file the container wrote" '[ "$(cat /w/s)" = short ]'
gx "echo container > /w/r; cat /w/r >/dev/null"
print -n replaced > $work/r.tmp; mv $work/r.tmp $work/r
until_seen "Mac replace by rename of a file the container wrote" '[ "$(cat /w/r)" = replaced ]'
gx "echo first > /w/h; exec 3</w/h; printf second > /w/h; cat /w/h >/dev/null; sleep 5 & wait" &
sleep 0.5; print -n 'third!' > $work/h
until_seen "Mac edit after two container writes" '[ "$(cat /w/h)" = "third!" ]'
wait

docker rm -f tugbench-written >/dev/null
echo "== $failures failures"
(( failures == 0 ))
