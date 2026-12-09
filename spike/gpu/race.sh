#!/bin/sh
# Runs one scripted race in the running game VM (run-window.sh game) and collects its numbers into
# share/results/race-<label>/: STK's log (profile summary and, with --fps-debug, every frame), the window's log lines and the app's CPU and memory.
# Usage: race.sh <label> <game size WxH> <vulkan|opengl> <zink|llvmpipe> [race arguments]
set -eu
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
share=$S/vm/share
label=$1 size=$2 driver=$3 gl=$4
race=${5:---profile-laps=1 --numkarts=5 --track=lighthouse --seed=1 --fps-debug}
dir=$share/results/race-$label
mkdir -p "$dir"
sed -i '' "s/render_driver=\"[a-z0-9]*\"/render_driver=\"$driver\"/" "$share/stk-config/config-0.10/config.xml"
menu=$(cat "$share/game.env")
cat > "$share/game.env" <<ENV
game_size=$size
gl=$gl
stk_env="-e LANG=C.UTF-8 -e USER=Tux"
stk_args="$race"
ENV
# Start from a session that is up, so the one counted next is the race.
until log=$(ls -t "$share"/results/game-*.log | head -1) && grep -aq GrandPrixManager "$log" && ! grep -aq "ended: exit" "$log"; do sleep 1; done
sessions=$(ls "$share"/results/game-*.log | wc -l)
echo 'docker kill game' > "$share/cmd.sh"
until [ "$(ls "$share"/results/game-*.log | wc -l)" -gt "$sessions" ]; do sleep 1; done
log=$(ls -t "$share"/results/game-*.log | head -1)
echo "$menu" > "$share/game.env"
pid=$(pgrep -f TugGpuSpike.app/Contents/MacOS)
first=$(( $(wc -l < "$S/vm/window.log") + 1 ))
echo "race $label in $log, app $pid"
until grep -aq "ended: exit" "$log"; do
  echo "$(date +%s) $(ps -o %cpu= -o rss= -p "$pid") $(footprint -p "$pid" 2>/dev/null | awk '/phys_footprint:/ {print $2 $3; exit}')" >> "$dir/app.txt"
  sleep 2
done
tail -n +"$first" "$S/vm/window.log" > "$dir/window.log"
cp "$log" "$dir/stk.log"
echo "race $label done"
