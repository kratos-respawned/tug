# Sourced by the tug scripts: the tug command, Docker through the tug context, the tugd process.
# Measurements that leave the VM idle need a longer idle stop than the default 60 s, in
# ~/.tug/config.json: {"idleStopSeconds": 3600}
tug_root=${0:A:h:h:h:h}
tug=$tug_root/build/tug/bin/tug
export DOCKER_CONTEXT=tug
export PROC_PATTERN="^$tug_root/build/tug/bin/tugd"
