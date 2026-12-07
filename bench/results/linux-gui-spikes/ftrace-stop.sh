cd /sys/kernel/tracing
echo 0 > tracing_on
grep virtio_gpu_primary_plane_update trace | awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9]+\.[0-9]+:$/) {sub(":","",$i); print $i}}'
