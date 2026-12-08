cd /sys/kernel/tracing
echo 0 > tracing_on
echo virtio_gpu_primary_plane_update > set_ftrace_filter
echo function > current_tracer
echo 16384 > buffer_size_kb
echo > trace
echo 1 > tracing_on
