#!/bin/bash
# usage: [TUG_HOME=~/.tug-perf OWNER_DIR=<folder>] owner_users.sh   Container users of different uids in one Mac folder (trial/own/users), and what the
# Mac sees of their files.
export DOCKER_CONTEXT=${TUG_HOME:+tug-perf}
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
dir=${OWNER_DIR:-/Users/kratos/hehe/tug/trial/own/users}
rm -rf $dir; mkdir -p $dir; chmod 755 $dir
check() { if [ "$2" = "$3" ]; then echo "PASS  $1  $2"; else echo "FAIL  $1  got [$2] want [$3]"; fi; }
as() { local user=$1; shift; docker run --rm --user $user -v $dir:/w -w /w alpine sh -c "$*" 2>&1; }

check "1000 creates a file, folder and script" "$(as 1000:1000 'echo a > a; mkdir d; printf "#!/bin/sh\necho ran\n" > run.sh; chmod 755 run.sh; stat -c "%u:%g %a" a d run.sh | tr "\n" " "')" "1000:1000 644 1000:1000 755 1000:1000 755 "
check "12345 sees them as its own and edits" "$(as 12345 'stat -c "%u:%g" a; echo b >> a; cat a; ./run.sh; touch d/x; rm d/x && echo removed' | tr '\n' ' ')" "12345:0 a b ran removed "
check "12345 creates, 1000 edits and deletes" "$(as 12345 'echo c > c'; as 1000:1000 'echo d >> c; cat c; rm c && echo gone' | tr '\n' ' ')" "c d gone "
check "root sees root" "$(as 0 'stat -c "%u:%g" a')" "0:0"
check "chown succeeds" "$(as 0 'chown 999:999 a && echo ok')" "ok"
check "chmod keeps the mode, also on the Mac" "$(as 1000:1000 'chmod 600 a; stat -c %a a') $(stat -f %Lp $dir/a)" "600 600"
check "set-group-ID folder passes the bit to new folders" "$(as 1000:1000 'mkdir g; chmod 2775 g; mkdir g/sub; stat -c %a g g/sub' | tr '\n' ' ')" "2775 2755 "
check "Mac owner and modes of container files" "$(stat -f '%Su %Mp%Lp' $dir/d $dir/run.sh $dir/g/sub | tr '\n' ' ')" "$(id -un) 0755 $(id -un) 0755 $(id -un) 2755 "
check "no override xattr written" "$(find $dir -print0 | xargs -0 xattr 2>/dev/null | grep -c user.containers.override_stat)" "0"
check "a file chmod 444 in a container is read only for a user" "$(as 1000:1000 'chmod 444 a; stat -c %a a; { echo x >> a; } 2>/dev/null || echo denied' | tr '\n' ' ')" "444 denied "
check "root may still write it, as on Linux" "$(as 0 'echo x >> a && echo wrote')" "wrote"
check "a read-only folder made by root stays usable by root" "$(as 0 'mkdir ro; chmod 555 ro; touch ro/f && rm ro/f && chmod 755 ro && echo ok')" "ok"
as 0 'chmod 644 a'
mkdir -p $dir/repo && git -C $dir/repo init -q && git -C $dir/repo -c user.email=t@t -c user.name=t commit -q --allow-empty -m one
check "git as root on a Mac repo" "$(docker run --rm -v $dir/repo:/r -w /r node:24 git status --short 2>&1 | head -2)" ""
check "git as 1000 on a Mac repo" "$(docker run --rm --user 1000:1000 -e HOME=/tmp -v $dir/repo:/r -w /r node:24 git log --oneline 2>&1 | grep -c dubious)" "0"
mkdir -p $dir/npm && cp ${NODEAPP:-/Users/kratos/hehe/tug/trial/nodeapp}/package*.json $dir/npm/
check "npm ci as uid 1000" "$(docker run --rm --user 1000:1000 -e HOME=/tmp -e NPM_CONFIG_UPDATE_NOTIFIER=false -v $dir/npm:/app -w /app node:24 sh -c 'npm install --package-lock-only --no-audit --no-fund >/dev/null 2>&1 && npm ci --no-audit --no-fund >/dev/null 2>&1 && node -e "require(\"express\"); console.log(\"ok\")"' 2>&1)" "ok"
