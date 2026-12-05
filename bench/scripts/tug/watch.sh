#!/bin/zsh
# Usage: ./watch.sh [ROUNDS]   File events in a container for changes made on the Mac: event types,
# latency per watcher, a dev loop, a 1000 file burst, a container's own events, and that the Mac files
# are left alone. Needs Tug installed and the tugbench-watch image (built from watch/Dockerfile).
source ${0:A:h}/tug.sh
zmodload zsh/datetime
tools=${0:A:h}/watch
work=$tug_root/bench/tmp/watch
rounds=${1:-20}
failures=0
verdict() {  # verdict NAME OK DETAIL
  if [[ $2 == 1 ]]; then echo "RESULT PASS $1  $3"; else echo "RESULT FAIL $1  $3"; (( failures++ )); fi
}
# until_true SECONDS COMMAND   Seconds until COMMAND succeeds, polled every 5 ms, or "never".
until_true() {
  local t0=$EPOCHREALTIME
  while (( EPOCHREALTIME - t0 < $1 )); do
    eval $2 >/dev/null 2>&1 && { printf %.3f $(( EPOCHREALTIME - t0 )); return; }
    sleep 0.005
  done
  echo never
}
quantiles() { print -l $@ | sort -n | awk '{a[NR]=$1} END {printf "median %.3f s, worst %.3f s", a[int((NR+1)/2)], a[NR]}'; }

docker rm -f tugbench-watchers tugbench-express tugbench-tsc tugbench-burst >/dev/null 2>&1
rm -rf $work; mkdir -p $work/tree/stable $work/ack
for i in {1..50}; do print "stable $i" > $work/tree/stable/s$i.txt; done
print "first line" > $work/tree/edit.txt
print saved > $work/tree/save.txt

echo "== every watcher, $rounds rounds of six kinds of Mac change"
docker run -d --name tugbench-watchers -v $work/tree:/w -v $work/ack:/ack -v $tools:/ack-tools:ro tugbench-watch /ack-tools/watchers.sh >/dev/null
until [[ $(grep -c ready $work/ack/{recursive,flat,chokidar}.log 2>/dev/null | grep -c ':1') == 3 && -s $work/ack/nodemon.log ]]; do sleep 0.1; done
sleep 1
out=$(python3 $tools/driver.py $work/tree $work/ack $rounds)
print -r -- $out
(( failures += $(print -r -- $out | grep -c 'RESULT FAIL') ))
docker rm -f tugbench-watchers >/dev/null

echo "\n== dev loop: Express under nodemon, edited on the Mac"
mkdir -p $work/app
write_app() { print "const app = require('express')(); app.get('/', (q, r) => r.send('version $1')); app.listen(3000);" > $work/app/${2:-app.js}; }
write_app 0
docker run -d --name tugbench-express -p 127.0.0.1:18081:3000 -v $work/app:/app -w /app tugbench-watch nodemon -q app.js >/dev/null
until_true 20 '[[ $(curl -s localhost:18081) == "version 0" ]]' >/dev/null
times=()
for i in {1..10}; do
  # nodemon drops a save that comes about 60 ms after its last restart; people save less often than that.
  sleep 0.3
  if (( i % 2 )); then write_app $i; else write_app $i .app.js.swp; mv $work/app/.app.js.swp $work/app/app.js; fi
  times+=$(until_true 10 "[[ \$(curl -s localhost:18081) == 'version $i' ]]")
done
echo "seconds from the save on the Mac to the new response (odd: write in place, even: save by rename): $times"
verdict "Express restarts and serves the edit" $([[ ${times[(I)never]} == 0 ]] && echo 1 || echo 0) "$(quantiles $times)"
docker rm -f tugbench-express >/dev/null

echo "\n== dev loop: tsc --watch, edited on the Mac"
mkdir -p $work/ts/src
print '{ "compilerOptions": { "outDir": "dist", "target": "es2022" }, "include": ["src"] }' > $work/ts/tsconfig.json
print 'export const version: number = 0;' > $work/ts/src/index.ts
docker run -d --name tugbench-tsc -v $work/ts:/proj tugbench-watch tsc --watch --preserveWatchOutput -p /proj >/dev/null
until_true 30 "grep -q 'version = 0' $work/ts/dist/index.js" >/dev/null
times=()
for i in {1..10}; do
  print "export const version: number = $i;" > $work/ts/src/index.ts
  times+=$(until_true 10 "grep -q 'version = $i;' $work/ts/dist/index.js")
done
echo "seconds from the save on the Mac to the new dist/index.js on the Mac: $times"
verdict "tsc --watch recompiles the edit" $([[ ${times[(I)never]} == 0 ]] && echo 1 || echo 0) "$(quantiles $times)"
docker rm -f tugbench-tsc >/dev/null

echo "\n== 1000 files changed at once by git checkout on the Mac"
repo=$work/burst
mkdir -p $repo && cd $repo && git init -q -b a && git config user.email t@t && git config user.name t
for d in {1..20}; do mkdir -p src/m$d; for f in {1..50}; do print "a $d $f" > src/m$d/f$f.txt; done; done
git add -A && git commit -qm a && git checkout -qb b
for d in {1..20}; do for f in {1..45}; do print "b $d $f, longer on branch b" > src/m$d/f$f.txt; done; git rm -q src/m$d/f{46..50}.txt; mkdir -p src/n$d; for f in {1..5}; do print "new $d $f" > src/n$d/g$f.txt; done; done
git add -A && git commit -qm b && git checkout -q a
cd - >/dev/null
docker run -d --name tugbench-burst -v $repo:/repo -v $work/ack:/ack -v $tools:/ack-tools:ro tugbench-watch sh -c \
  'cd /ack && rm -f burst-*.log; node /ack-tools/ack.js chokidar /repo/src burst-chokidar.log & inotifywait -m -r -q -e modify,attrib,close_write,move,create,delete,delete_self --format "%e %w%f" /repo/src >> burst-inotify.log & wait' >/dev/null
until_true 20 "grep -q ready $work/ack/burst-chokidar.log" >/dev/null; sleep 1
sums() { (cd $1 && find src -type f | sort | xargs shasum -a 256); }
since() { tail -c +$(( $2 + 1 )) $work/ack/burst-$1.log; }
for branch in b a b; do
  from_chokidar=$(stat -f %z $work/ack/burst-chokidar.log); from_inotify=$(stat -f %z $work/ack/burst-inotify.log)
  folders_before=($(ls $repo/src))
  t0=$EPOCHREALTIME
  git -C $repo checkout -q $branch
  checkout=$(( EPOCHREALTIME - t0 ))
  changed=($(git -C $repo diff --name-only HEAD@{1} HEAD | sed 's|^src/||'))
  same=$(until_true 10 "[[ \"\$(docker exec tugbench-burst sh -c 'cd /repo && find src -type f | sort | xargs sha256sum')\" == \"\$(sums $repo)\" ]]")
  quiet=$(until_true 20 "s1=\$(cat $work/ack/burst-*.log | wc -c); sleep 0.5; [[ \$s1 == \$(cat $work/ack/burst-*.log | wc -c) ]]")
  chokidar_events=$(since chokidar $from_chokidar); inotify_events=$(since inotify $from_inotify)
  folders_after=($(ls $repo/src))
  missing=(); imissing=()
  for file in $changed; do
    print -r -- $chokidar_events | grep -aq " $file$" || missing+=$file
    # Like on a local disk, inotifywait -r learns of a new or removed folder's files through the folder's event.
    folder=${file%%/*}
    [[ ${folders_before[(Ie)$folder]} == 0 || ${folders_after[(Ie)$folder]} == 0 ]] && target=$folder || target=$file
    print -r -- $inotify_events | grep -aq " /repo/src/$target/\{0,1\}$" || imissing+=$file
  done
  echo "checkout $branch: ${#changed} files changed, git took $(printf %.3f $checkout) s, container matched the Mac $same s after git started," \
    "watchers done $quiet s later, chokidar $(print -r -- $chokidar_events | wc -l | tr -d ' ') events, inotify $(print -r -- $inotify_events | wc -l | tr -d ' ') events"
  if (( ${#missing} + ${#imissing} )); then
    folder=${${missing[1]:-$imissing[1]}%%/*}
    echo "      chokidar on $folder: $(print -r -- $chokidar_events | grep -a " $folder\(/\|$\)" | tr '\n' '|')"
    echo "      inotify on $folder: $(print -r -- $inotify_events | grep -a "src/$folder\(/\|$\)" | tr '\n' '|')"
  fi
  verdict "checkout $branch: every file has the Mac's content in the container" $([[ $same != never ]] && echo 1 || echo 0) "after $same s"
  verdict "checkout $branch: chokidar got an event for every changed file" $(( ${#missing} == 0 )) "${#missing} of ${#changed} without an event ${missing[1,5]}"
  verdict "checkout $branch: inotifywait got an event for every changed file, or for its new or removed folder" $(( ${#imissing} == 0 )) "${#imissing} of ${#changed} without an event ${imissing[1,5]}"
done
docker rm -f tugbench-burst >/dev/null

echo "\n== a container's own changes give the same events on the bind mount as on a named volume"
mkdir -p $work/own
docker volume create tugbench-own >/dev/null
own_events() {
  docker run --rm -v $work/own:/b -v tugbench-own:/v tugbench-watch sh -c "
    rm -rf $1/t; mkdir $1/t; cd $1/t
    inotifywait -m -r -q --format '%e %f' . > /tmp/events & sleep 0.5
    echo a > f; echo b >> f; mv f g; chmod 600 g; mkdir d; touch d/x; echo y > d/x; mv d/x d/z; rm d/z; rmdir d; ln -s g s; rm s g
    sleep 1; kill \$!; cat /tmp/events"
}
bind=$(own_events /b); volume=$(own_events /v)
echo "bind mount:   $(print -r -- $bind | tr '\n' ' ')"
echo "named volume: $(print -r -- $volume | tr '\n' ' ')"
# inotify folds an event into an identical one the reader has not read yet, which depends on timing.
bind=$(print -r -- $bind | uniq); volume=$(print -r -- $volume | uniq)
verdict "container's own events on the bind mount equal a named volume's" $([[ $bind == $volume ]] && echo 1 || echo 0) \
  "$(print -r -- $bind | wc -l | tr -d ' ') and $(print -r -- $volume | wc -l | tr -d ' ') events after folding repeats"
[[ $bind == $volume ]] || diff <(print -r -- $volume) <(print -r -- $bind)
docker volume rm tugbench-own >/dev/null
echo "== $failures failures"
