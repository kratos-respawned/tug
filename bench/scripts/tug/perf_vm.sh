#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-<name>] ./perf_vm.sh start [libkrun.dylib] [syscount] | stop   A hand-started tugd
# from this checkout with its state in TUG_HOME (~/.tug-perf by default) and a docker context of the folder's
# name without the dot, next to an installed Tug. A library given replaces build/tug/lib's.
# "syscount" inserts the host call counter.
root=${0:A:h:h:h:h}
export TUG_HOME=${TUG_HOME:-$HOME/.tug-perf}
context=${${TUG_HOME:t}#.}
case $1 in
start)
  docker context inspect $context >/dev/null 2>&1 || docker context create $context --docker host=unix://$TUG_HOME/docker.sock >/dev/null
  if [[ -n $2 ]]; then
    cp $2 $root/build/tug/lib/libkrun.dylib
    codesign --force --sign - $root/build/tug/lib/libkrun.dylib 2>/dev/null
  fi
  if [[ $3 == syscount ]]; then
    cc -O2 -dynamiclib -o $root/bench/tmp/syscount.dylib ${0:A:h}/syscount/syscount.c
    export DYLD_INSERT_LIBRARIES=$root/bench/tmp/syscount.dylib SYSCOUNT_OUT=$TUG_HOME/syscalls.txt SYSCOUNT_EVERY=1
  fi
  $root/build/tug/bin/tugd > $TUG_HOME/tugd.out 2>&1 &!
  echo $! > $TUG_HOME/started.pid
  until docker --context $context version >/dev/null 2>&1; do sleep 0.2; done
  tail -1 $TUG_HOME/tugd.out ;;
stop)
  pid=$(cat $TUG_HOME/started.pid)
  kill $pid
  while kill -0 $pid 2>/dev/null; do sleep 0.2; done ;;
esac
