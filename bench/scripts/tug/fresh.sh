#!/bin/zsh
# Usage: ./fresh.sh   Bind mount correctness on Tug: changes on either side seen within 1 s, git, npm,
# links, modes, owners as the viewer, locks, file events, and fsynced data after kill -9 of tugd.
# Every "seen" line gives the seconds until a check first held, counted from the change (docker exec
# start-up included), and passes under 1 s. Needs Tug installed and the tugbench-npmcache volume, which
# bind_bench.sh creates.
source ${0:A:h}/tug.sh
zmodload zsh/datetime
helpers=${0:A:h}/fresh
work=$tug_root/bench/tmp/fresh
img=node:24
failures=0

rm -rf $work; mkdir -p $work/{m,c,neg,links,own,ino,k,tools}
cp $helpers/*.js $work/tools/
docker rm -f tugbench-fresh tugbench-fresh2 tugbench-lock >/dev/null 2>&1
docker run -d --name tugbench-fresh -v $work:/w $img sleep infinity >/dev/null
docker run -d --name tugbench-fresh2 -v $work:/w $img sleep infinity >/dev/null
gx() { docker exec tugbench-fresh sh -c "$1"; }

verdict() {  # verdict NAME OK DETAIL
  if [[ $2 == 1 ]]; then echo "PASS  $1  $3"; else echo "FAIL  $1  $3"; (( failures++ )); fi
}
# seen guest|mac T0 NAME CONDITION ...   Polls the conditions in the container or on the Mac.
seen() {
  local where=$1 t0=$2; shift 2
  local out
  if [[ $where == guest ]]; then out=$(docker exec tugbench-fresh node /w/tools/check.js "$@")
  else out=$(node $work/tools/check.js "$@"); fi
  local total=$(( EPOCHREALTIME - t0 ))
  print -r -- $out | while read -r line; do
    local name=${line% *} t=${line##* }
    if [[ $t == never ]]; then verdict "$name" 0 "not seen in 3 s"
    else verdict "$name" $(( t < 1.0 && total < 1.0 )) "seen after $t s, all checks done $(printf %.3f $total) s after the change"; fi
  done
}

echo "== Mac changes seen in the container (cat and ls are new processes; the poller is one process)"
docker exec -d tugbench-fresh sh -c 'mkdir -p /tmp/w && node /w/tools/watch.js /w/m/f /tmp/w'
sleep 0.5
step() {  # step NAME MAC_COMMAND CHECK ...   Primes the guest caches, changes the file on the Mac, polls.
  local name=$1 change=$2; shift 2
  gx 'ls /w/m >/dev/null; cat /w/m/f /w/m/g >/dev/null 2>&1'
  local t0=$EPOCHREALTIME
  eval $change
  local expected=$(stat -f '%z %m' $work/m/f 2>/dev/null)
  seen guest $t0 "${@//EXPECTED/$expected}"
}
step create 'print -n v1 > $work/m/f' \
  "create: ls" 'ls /w/m | grep -qx f' "create: cat" '[ "$(cat /w/m/f)" = v1 ]' \
  "create: stat poller" '[ "$(cat /tmp/w/stat)" = "EXPECTED" ]' \
  "create: reread poller" '[ "$(cat /tmp/w/reread)" = v1 ]'
step "edit in place" 'print -n "version two" > $work/m/f' \
  "edit: cat" '[ "$(cat /w/m/f)" = "version two" ]' \
  "edit: stat poller" '[ "$(cat /tmp/w/stat)" = "EXPECTED" ]' \
  "edit: reread poller" '[ "$(cat /tmp/w/reread)" = "version two" ]' \
  "edit: held descriptor" '[ "$(cat /tmp/w/held)" = "version two" ]'
step "edit by rename (editor save)" 'print -n "v3, saved by rename" > $work/m/f.tmp; mv $work/m/f.tmp $work/m/f' \
  "save: cat" '[ "$(cat /w/m/f)" = "v3, saved by rename" ]' \
  "save: stat poller" '[ "$(cat /tmp/w/stat)" = "EXPECTED" ]' \
  "save: reread poller" '[ "$(cat /tmp/w/reread)" = "v3, saved by rename" ]'
step rename 'mv $work/m/f $work/m/g' \
  "rename: ls" '[ "$(ls /w/m)" = g ]' "rename: cat new name" '[ "$(cat /w/m/g)" = "v3, saved by rename" ]' \
  "rename: old name gone" '! cat /w/m/f' "rename: poller sees old name gone" '[ "$(cat /tmp/w/stat)" = missing ]'
step delete 'rm $work/m/g' \
  "delete: ls" '[ -z "$(ls /w/m)" ]' "delete: cat" '! cat /w/m/g'
gx 'pkill -f watch.js'

echo "== container changes seen on the Mac"
mkdir -p $work/tools/state
node $work/tools/watch.js $work/c/f $work/tools/state & macwatch=$!
sleep 0.5
cstep() {
  local name=$1 change=$2; shift 2
  local t0=$EPOCHREALTIME
  gx $change
  seen mac $t0 "$@"
}
st=$work/tools/state
cstep create 'printf v1 > /w/c/f' \
  "create: ls" "ls $work/c | grep -qx f" "create: cat" "[ \"\$(cat $work/c/f)\" = v1 ]" \
  "create: stat poller" "[ \"\$(cat $st/stat)\" = \"\$(stat -f '%z %m' $work/c/f)\" ]" \
  "create: reread poller" "[ \"\$(cat $st/reread)\" = v1 ]"
cstep "edit in place" 'printf "version two" > /w/c/f' \
  "edit: cat" "[ \"\$(cat $work/c/f)\" = 'version two' ]" \
  "edit: stat poller" "[ \"\$(cut -d' ' -f1 $st/stat)\" = 11 ]" \
  "edit: reread poller" "[ \"\$(cat $st/reread)\" = 'version two' ]" \
  "edit: held descriptor" "[ \"\$(cat $st/held)\" = 'version two' ]"
cstep "edit by rename" 'printf "v3, saved by rename" > /w/c/f.tmp && mv /w/c/f.tmp /w/c/f' \
  "save: cat" "[ \"\$(cat $work/c/f)\" = 'v3, saved by rename' ]" \
  "save: reread poller" "[ \"\$(cat $st/reread)\" = 'v3, saved by rename' ]"
cstep rename 'mv /w/c/f /w/c/g' \
  "rename: ls" "[ \"\$(ls $work/c)\" = g ]" "rename: poller sees old name gone" "[ \"\$(cat $st/stat)\" = missing ]"
cstep delete 'rm /w/c/g' "delete: ls" "[ -z \"\$(ls $work/c)\" ]"
kill $macwatch

echo "== a name looked up and missing, then created on the Mac"
gx 'stat /w/neg/x >/dev/null 2>&1; ls /w/neg/x >/dev/null 2>&1; true'
t0=$EPOCHREALTIME; print hello > $work/neg/x
seen guest $t0 "negative lookup then create: cat" '[ "$(cat /w/neg/x)" = hello ]' "negative lookup then create: ls" 'ls /w/neg | grep -qx x'
gx 'mkdir /w/neg/d 2>/dev/null; rmdir /w/neg/d; stat /w/neg/d >/dev/null 2>&1; true'
t0=$EPOCHREALTIME; mkdir $work/neg/d
seen guest $t0 "deleted dir made again on the Mac: cd" 'cd /w/neg/d'

echo "== git status after Mac edits"
git -C $work init -q repo && print one > $work/repo/a.txt && git -C $work/repo add a.txt && git -C $work/repo -c user.name=t -c user.email=t@t commit -qm one
gx 'git config --global --add safe.directory "*"'
clean=$(gx 'git -C /w/repo status --porcelain'); verdict "git status clean before the edit" $(( ${#clean} == 0 )) "'$clean'"
gx 'git -C /w/repo status --porcelain >/dev/null'
t0=$EPOCHREALTIME; print two > $work/repo/a.txt
seen guest $t0 "git status shows a same-size Mac edit" '[ "$(git -C /w/repo status --porcelain)" = " M a.txt" ]'
t0=$EPOCHREALTIME; print -n "longer content" > $work/repo/b.txt; git -C $work/repo checkout -q a.txt
seen guest $t0 "git status after checkout and a new file" '[ "$(git -C /w/repo status --porcelain)" = "?? b.txt" ]'
macview=$(git -C $work/repo status --porcelain | tr '\n' ' ')
gx 'cd /w/repo && git add b.txt && git -c user.name=t -c user.email=t@t commit -qm two'
verdict "commit made in the container is clean on the Mac" $(( $(git -C $work/repo status --porcelain | wc -l) == 0 )) "log: $(git -C $work/repo log --oneline | wc -l | tr -d ' ') commits, Mac status before commit: $macview"

tries=0; seen_all=0
for i in $(seq 20); do
  rm -rf $work/race; git -C $work init -q race; print one > $work/race/a.txt
  git -C $work/race add a.txt; git -C $work/race -c user.name=t -c user.email=t@t commit -qm one
  gx 'git -C /w/race status --porcelain >/dev/null'
  print two > $work/race/a.txt
  out=$(gx 'i=0; until [ "$(git -C /w/race status --porcelain)" = " M a.txt" ]; do i=$((i+1)); [ $i -gt 50 ] && exit 1; sleep 0.02; done; echo seen')
  (( tries++ )); [[ $out == seen ]] && (( seen_all++ ))
done
verdict "git status shows a same-size Mac edit made in the same second as the commit" $(( seen_all == tries )) "$seen_all of $tries tries within 1 s"

echo "== npm ci on the bind mount, then require('express')"
mkdir -p $work/npm && cp $tug_root/bench/tmp/proj-large/package*.json $work/npm/
out=$(docker run --rm -e NPM_CONFIG_UPDATE_NOTIFIER=false -v tugbench-npmcache:/root/.npm -v $work/npm:/app -w /app $img sh -c \
  'npm ci --prefer-offline --no-audit --no-fund --loglevel=error >/dev/null && node -e "require(\"express\"); require(\"next\"); console.log(\"ok\")"' 2>&1)
verdict "npm ci then require('express') in the container" $([[ $out == ok ]] && echo 1 || echo 0) "$out"
out=$(cd $work/npm && node -e 'require("express"); console.log(require("express/package.json").version)' 2>&1)
verdict "the same node_modules used on the Mac" $([[ $out == 4.* ]] && echo 1 || echo 0) "express $out"
count=$(find $work/npm/node_modules -type f | wc -l | tr -d ' ')
verdict "file count Mac vs container" $(( count == $(gx 'find /w/npm/node_modules -type f | wc -l') )) "$count files"

echo "== links made in the container, seen on the Mac"
gx 'cd /w/links && echo one > f && ln f hard && ln -s f soft && ln -s missing dangling && mkdir d && echo in > d/x && ln -s d dlink'
l=$work/links
verdict "hard link: same inode on the Mac" $(( $(stat -f %i $l/f) == $(stat -f %i $l/hard) )) "inode $(stat -f %i $l/f), links $(stat -f %l $l/f)"
verdict "hard link: link count 2 on the Mac" $(( $(stat -f %l $l/f) == 2 )) ""
verdict "symlink: target on the Mac" $([[ $(readlink $l/soft) == f && $(cat $l/soft) == one ]] && echo 1 || echo 0) "soft -> $(readlink $l/soft)"
verdict "dangling symlink kept" $([[ -L $l/dangling && ! -e $l/dangling ]] && echo 1 || echo 0) "-> $(readlink $l/dangling)"
verdict "symlink to a directory" $([[ $(cat $l/dlink/x) == in ]] && echo 1 || echo 0) ""
gx 'cat /w/links/hard >/dev/null'
t0=$EPOCHREALTIME; print two > $l/f
seen guest $t0 "Mac edit seen through the container's hard link" '[ "$(cat /w/links/hard)" = two ]'
gx 'rm /w/links/f'
verdict "hard link keeps the data after the container removes the other name" $([[ $(cat $l/hard) == two && $(stat -f %l $l/hard) == 1 ]] && echo 1 || echo 0) "links $(stat -f %l $l/hard)"

echo "== modes and owners: the same steps on the bind mount and on a named volume must give the same result"
cat > $work/tools/owners.sh <<'EOF'
cd $1 && rm -rf t && mkdir t && chown 1000:1000 t && cd t
touch a && chmod 640 a && chown 1000:1000 a && echo data >> a
mkdir d && chmod 2750 d && chown 1000:50 d && touch d/x
touch s && chmod 4755 s && chown 1000:1000 s
ln -s a link && chown -h 1000:1000 link
(umask 027; touch u; mkdir ud)
touch r && chmod 444 r
EOF
cat > $work/tools/owners_user.sh <<'EOF'
cd $1/t && echo user >> s && echo user >> a && echo new > n && mkdir nd && chmod 700 nd && touch nd/y
cat r >/dev/null && ! (echo x >> r) 2>/dev/null && echo "read-only file refused a write"
EOF
listing='cd $1/t && find . | sort | while read p; do [ -d "$p" ] && stat -c "%n %u:%g %a %F" "$p" || stat -c "%n %u:%g %a %F %s" "$p"; done'
docker volume rm tugbench-own >/dev/null 2>&1
for where in /w/own /v; do
  docker run --rm -v $work:/w -v tugbench-own:/v $img sh /w/tools/owners.sh $where
  docker run --rm --user 1000:1000 -v $work:/w -v tugbench-own:/v $img sh /w/tools/owners_user.sh $where > $work/tools/user_${where:t}.txt 2>&1
  docker run --rm -v $work:/w -v tugbench-own:/v $img sh -c "$listing" _ $where > $work/tools/list_${where:t}.txt
done
docker volume rm tugbench-own >/dev/null
# A bind mount shows the Mac user's files as owned by whoever looks, here root: only modes are compared.
modes() { awk '{ $2 = ""; print }' $1; }
if diff <(modes $work/tools/list_v.txt) <(modes $work/tools/list_own.txt) >/dev/null && diff $work/tools/user_v.txt $work/tools/user_own.txt >/dev/null; then
  verdict "modes match a named volume, root and uid 1000" 1 "$(wc -l < $work/tools/list_own.txt | tr -d ' ') entries"
else
  verdict "modes match a named volume, root and uid 1000" 0 "$(diff <(modes $work/tools/list_v.txt) <(modes $work/tools/list_own.txt) | tr '\n' ' ') $(diff $work/tools/user_v.txt $work/tools/user_own.txt | tr '\n' ' ')"
fi
owners=$(awk '{ print $2 }' $work/tools/list_own.txt | sort -u | tr '\n' ' ')
verdict "bind mount owners are the viewer, root" $([[ $owners == "0:0 " ]] && echo 1 || echo 0) "$owners"
sed 's/^/      /' $work/tools/list_own.txt; sed 's/^/      /' $work/tools/user_own.txt
echo "      on the Mac: $(cd $work/own/t && stat -f '%N %Su:%Sg %Sp' a s d nd | tr '\n' ';')"
print -n mac > $work/own/macfile && chmod 644 $work/own/macfile
before=$(gx 'stat -c "%u:%g %a" /w/own/macfile')
t0=$EPOCHREALTIME; chmod 600 $work/own/macfile
seen guest $t0 "Mac chmod seen in the container (was $before)" '[ "$(stat -c %a /w/own/macfile)" = 600 ]'

echo "== locks between two containers"
docker run -d --name tugbench-lock -v $work:/w $img sh -c 'flock /w/lockfile -c "touch /w/locked; sleep 4"' >/dev/null
until [[ -e $work/locked ]]; do sleep 0.1; done
docker exec tugbench-fresh2 flock -n /w/lockfile true; rc=$?
verdict "flock: second container is refused while the first holds it" $(( rc == 1 )) "exit $rc"
t0=$EPOCHREALTIME; docker exec tugbench-fresh2 flock -w 8 /w/lockfile true; rc=$?
verdict "flock: second container gets it when the first lets go" $(( rc == 0 )) "waited $(printf %.1f $(( EPOCHREALTIME - t0 ))) s"
docker rm -f tugbench-lock >/dev/null
py='import fcntl, sys, time; f = open("/w/lockfile2", "w"); fcntl.lockf(f, fcntl.LOCK_EX | (fcntl.LOCK_NB if sys.argv[1] == "try" else 0)); open("/w/locked2", "w"); time.sleep(float(sys.argv[2]))'
docker exec -d tugbench-fresh python3 -c "$py" hold 4
until [[ -e $work/locked2 ]]; do sleep 0.1; done
docker exec tugbench-fresh2 python3 -c "$py" try 0 2>/dev/null; rc=$?
verdict "fcntl lock: second container is refused while the first holds it" $(( rc != 0 )) "exit $rc"
sleep 4.5; docker exec tugbench-fresh2 python3 -c "$py" try 0; rc=$?
verdict "fcntl lock: free again after the first lets go" $(( rc == 0 )) "exit $rc"

echo "== file events"
docker run --rm -v tugbench-npmcache:/root/.npm -v $work/tools:/t $img npm install --prefix /t/watchers --no-audit --no-fund --loglevel=error chokidar@4 nodemon@3 >/dev/null 2>&1
events() {  # events MODE   Starts a watcher, makes changes from the other container and from the Mac.
  local mode=$1 cmd
  case $mode in
    native|polling|chokidar) cmd="CHOKIDAR=/w/tools/watchers/node_modules/chokidar node /w/tools/events.js /w/ino ${mode/chokidar/plain}" ;;
    nodemon) cmd="/w/tools/watchers/node_modules/.bin/nodemon -q -w /w/ino -e txt -x 'echo restart >> /tmp/events'" ;;
    nodemon-L) cmd="/w/tools/watchers/node_modules/.bin/nodemon -q -L -w /w/ino -e txt -x 'echo restart >> /tmp/events'" ;;
  esac
  gx 'rm -f /tmp/events; touch /tmp/events'
  docker exec -d tugbench-fresh sh -c "$cmd"
  sleep 2
  local start=$(gx 'wc -l < /tmp/events')
  docker exec tugbench-fresh2 sh -c "echo a > /w/ino/$mode-container.txt"
  sleep 1.5
  local guest=$(gx 'wc -l < /tmp/events')
  print b > $work/ino/$mode-mac.txt
  sleep 1.5
  local mac=$(gx 'wc -l < /tmp/events')
  gx "pkill -f events.js; pkill -f nodemon; true"
  echo "      $mode: change from the other container gave $(( guest - start )) events, change from the Mac gave $(( mac - guest )) events"
  verdict "$mode sees a change made in another container" $(( guest - start > 0 )) "$(( guest - start )) events"
  verdict "$mode sees a Mac change" $(( mac - guest > 0 )) "$(( mac - guest )) events"
}
for mode in native chokidar polling nodemon nodemon-L; do events $mode; done

echo "== fsynced data after kill -9 of tugd"
docker volume rm tugbench-k >/dev/null 2>&1; docker volume create tugbench-k >/dev/null
docker run -d --name tugbench-k -v $work/k:/k -v tugbench-k:/v $img python3 -c '
import hashlib, os, time
for path in ("/k/data", "/v/data"):
    data = os.urandom(32 << 20)
    with open(path, "wb") as f:
        f.write(data); f.flush(); os.fsync(f.fileno())
    with open(path + ".sha", "w") as f:
        f.write(hashlib.sha256(data).hexdigest()); f.flush(); os.fsync(f.fileno())
with open("/k/unsynced", "wb") as f:
    f.write(b"written, never fsynced\n"); f.flush()
    open("/k/ready", "w").close()
    time.sleep(1000)' >/dev/null
until [[ -e $work/k/ready ]]; do sleep 0.1; done
pid=$([[ -n $TUG_HOME ]] && cat $TUG_HOME/started.pid || pgrep -f $PROC_PATTERN); kill -9 $pid
sleep 1
[[ -n $TUG_HOME ]] && ${0:A:h}/perf_vm.sh start >/dev/null
verdict "bind mount: fsynced 32 MiB on the Mac after kill -9" $([[ $(shasum -a 256 $work/k/data | cut -d' ' -f1) == $(cat $work/k/data.sha) ]] && echo 1 || echo 0) "sha256 matches, tugd $pid killed"
verdict "bind mount: written but not fsynced data on the Mac too" $([[ $(cat $work/k/unsynced) == "written, never fsynced" ]] && echo 1 || echo 0) ""
docker rm -f tugbench-k >/dev/null 2>&1
out=$(docker run --rm -v tugbench-k:/v $img sh -c '[ "$(sha256sum /v/data | cut -d" " -f1)" = "$(cat /v/data.sha)" ] && echo match')
verdict "named volume: fsynced 32 MiB back after kill -9 and restart" $([[ $out == match ]] && echo 1 || echo 0) "$out"
docker volume rm tugbench-k >/dev/null

docker rm -f tugbench-fresh tugbench-fresh2 >/dev/null 2>&1
echo "== $failures failures"
