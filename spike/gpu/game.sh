#!/bin/sh
# One SuperTuxKart session in the guest, behind a compositor on the DRM device. guest-spike.sh runs it again
# whenever it ends. Settings come from /Users/game.env, which the Mac side may rewrite between sessions:
#   compositor  gamescope | cage | weston | kmsdrm (SDL straight on KMS, no compositor)
#   game_size   size STK renders at, WxH; gamescope scales it to the output
#   refresh     gamescope's refresh in Hz; the window advertises the Mac display's rate in the EDID
#   gl          zink | llvmpipe
#   stk_args    extra SuperTuxKart arguments, for example a scripted race
#   stk_env     extra -e options for the container
#   stk_wrap    a command put before supertuxkart, so only the game sees it, for example env MANGOHUD=1
#   sound_test  1 plays a 440 Hz tone with speaker-test before the game starts
out=/Users/results
compositor=gamescope
output_size=2880x1800
game_size=2880x1800
refresh=120
gl=zink
stk_args=
stk_env=
stk_wrap=
sound_test=
[ -f /Users/game.env ] && . /Users/game.env
session=$(cut -d. -f1 /proc/uptime)
log=$out/game-$session.log
mkdir -p /Users/stk-config
gl_env="-e MESA_LOADER_DRIVER_OVERRIDE=zink"
[ "$gl" = llvmpipe ] && gl_env="-e LIBGL_ALWAYS_SOFTWARE=1"
stk="$stk_wrap supertuxkart --fullscreen --screensize=$game_size --log=1 $stk_args"
case $compositor in
# Touch mode 0 (hover) turns the window's touchscreen into cursor warps, which is how the cursor follows the Mac pointer.
gamescope) start="gamescope --backend drm -W ${output_size%x*} -H ${output_size#*x} -w ${game_size%x*} -h ${game_size#*x} -r $refresh -S fit --default-touch-mode 0 -- $stk" ;;
cage) start="cage -d -- $stk" ;;
weston) start="weston --backend=drm --shell=kiosk --continue-without-input --idle-time=0 -- $stk" ;;
kmsdrm) start="env SDL_VIDEODRIVER=kmsdrm $stk" ;;
esac
# The card has no mixer controls (the window sets a low host gain instead); OpenAL talks to ALSA directly, no sound server.
# Fedora's ALSA default goes to PipeWire, which does not run here, so the default is the card itself.
sound="printf 'pcm.!default plughw:0\\nctl.!default hw:0\\n' > /root/.asoundrc; amixer -c 0 scontrols; aplay -l"
[ "$sound_test" = 1 ] && sound="$sound; speaker-test -D default -c 2 -t sine -f 440 -l 1"
echo "session $session: $compositor, game $game_size, gl $gl, args: $stk_args" > "$log"
# udevd gets the kernel's uevents only in the guest's own network namespace (the guest has no network device).
docker rm -f game > /dev/null 2>&1
docker run --name game --rm --runtime runc --network host --privileged --device /dev/dri -v /dev/input:/dev/input \
  -v /Users/stk-config:/root/.config/supertuxkart -v $out:/results \
  -e LIBSEAT_BACKEND=noop -e XDG_RUNTIME_DIR=/tmp -e HOME=/root -e ALSOFT_DRIVERS=alsa \
  -e VK_DRIVER_FILES=/usr/share/vulkan/icd.d/virtio_icd.aarch64.json $gl_env $stk_env \
  tugspike/fedora-game:44 sh -c "/usr/lib/systemd/systemd-udevd --daemon; udevadm trigger --action=add; udevadm settle; $sound; exec $start" \
  >> "$log" 2>&1
echo "session $session ended: exit $?" >> "$log"
