#!/bin/zsh
# Usage: ./interfaces.sh OUT_DIR   Which life cycles leave vmenet interfaces on the Mac. Each case runs on
# its own and snapshots `ifconfig -l` and every vmenet and bridge1xx interface after each step.
# Needs ../../tmp/vmnet-hold, built from vmnet-hold/main.swift and signed with tugd.entitlements.
source ${0:A:h}/tug.sh
out=$1; mkdir -p $out
config=~/.tug/config.json
saved=$(cat $config 2>/dev/null)
hold=$tug_root/bench/tmp/vmnet-hold
compose=$tug_root/bench/tmp/interfaces-compose.yaml

snapshot() {  # snapshot NAME
  {
    ifconfig -l
    for name in $(ifconfig -l | tr ' ' '\n' | grep -E '^(vmenet|bridge1)'); do
      echo "$name $(ifconfig $name | grep -E 'flags|member|inet ' | tr -s '\t ' ' ' | tr '\n' ';')"
    done
  } > $out/$1.txt
  echo "$1: $(ifconfig -l | tr ' ' '\n' | grep -E '^(vmenet|bridge1)' | tr '\n' ' ')"
}
tugd_pid() { pgrep -f "^$tug_root/build/tug/bin/tugd" }
wait_gone() { while tugd_pid >/dev/null; do sleep 0.2; done }
settings() { print -r -- "$1" > $config }

$tug stop >/dev/null; wait_gone
settings '{"idleStopSeconds": 3600}'
snapshot 00_before

echo "== a: 10 start and stop cycles"
for i in {1..10}; do
  $tug start >/dev/null; snapshot a${i}_started
  $tug stop >/dev/null; wait_gone; snapshot a${i}_stopped
done

echo "== b: 5 kill -9 of a running tugd"
for i in {1..5}; do
  $tug start >/dev/null; snapshot b${i}_started
  kill -9 $(tugd_pid); wait_gone; sleep 1; snapshot b${i}_killed
done

echo "== c: failure paths"
settings '{"idleStopSeconds": 3600, "subnet": "192.168.139.0"}'
docker version >/dev/null 2>&1; wait_gone; snapshot c1_subnet_taken_by_a_mac_interface
grep "cannot start" ~/.tug/tugd.log | tail -1
settings '{"idleStopSeconds": 3600, "cpus": 0}'
docker version >/dev/null 2>&1; wait_gone; snapshot c2_vm_fails_after_network_started
grep "cannot start" ~/.tug/tugd.log | tail -1
settings '{"idleStopSeconds": 3600}'
for i in {1..3}; do
  docker version >/dev/null 2>&1 &
  until tugd_pid >/dev/null; do sleep 0.05; done
  sleep 0.15; kill -9 $(tugd_pid); wait_gone; wait; sleep 1; snapshot c3_${i}_killed_while_booting
done

echo "== d: a tugbench compose project with its own network, on OrbStack"
print 'services:\n  web:\n    image: alpine\n    command: sleep 600\n    networks: [own]\nnetworks:\n  own: {}' > $compose
docker --context orbstack compose -p tugbench-interfaces -f $compose up -d --quiet-pull >/dev/null 2>&1; snapshot d1_orbstack_project_up
docker --context orbstack compose -p tugbench-interfaces -f $compose down >/dev/null 2>&1; snapshot d2_orbstack_project_down
rm -f $compose

echo "== e: 192.168.205.0 held by another VM network, Tug falls back to .215"
$hold 192.168.205.0 > $out/e_hold.log 2>&1 &
holder=$!
sleep 2; snapshot e1_other_network_on_205
$tug start >/dev/null; snapshot e2_tug_started
grep "VM ready" ~/.tug/tugd.log | tail -1
$tug stop >/dev/null; wait_gone; snapshot e3_tug_stopped
kill -TERM $holder; wait $holder; snapshot e4_other_network_stopped

if [[ -n $saved ]]; then print -r -- $saved > $config; else rm -f $config; fi
