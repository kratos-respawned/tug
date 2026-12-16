#!/bin/sh
# One line about which app Android treats as on top, in the instance $1 (default android) of the dev tugd:
#   wm <task ids>     the window manager's freeform tasks, top first
#   input <task ids>  the order Android's input dispatcher hit-tests touches in, top first (SurfaceFlinger's order)
#   focus <task id>   the task whose window gets keys
set -eu
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
tug="$(cd "$(dirname "$0")/../.." && pwd)/build/tug/bin/tug"
"$tug" android shell "${1:-android}" -- sh -c '
  wm=$(dumpsys activity activities | sed -n "s/.*\* Task{[^ ]* #\([0-9]*\) type=standard.*mode=freeform.*/\1/p" | awk "!seen[\$0]++" | tr "\n" " ")
  input=$(dumpsys input | sed -n "s/^ *[0-9]*: name=.*inputConfig=0x0.*} t\([0-9]*\)}.*/\1/p" | awk "!seen[\$0]++" | tr "\n" " ")
  focus=$(dumpsys window | sed -n "s/.*mFocusedApp=.*} t\([0-9]*\)}.*/\1/p")
  echo "wm $wm| input $input| focus $focus"
'
