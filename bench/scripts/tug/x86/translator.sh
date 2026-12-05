#!/bin/zsh
# Usage: ./translator.sh fex|qemu   Switches the running VM's x86 translator, for comparisons only. Boot
# picks FEX again. The registration opens the binary at once (flag F), so it works in every container.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
magic='\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00'
mask='\xff\xff\xff\xff\xff\xfe\xfe\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff'
case $1 in
  qemu) script="echo 0 > FEX-x86_64; echo 0 > FEX-x86; [ -e qemu-x86_64 ] || echo ':qemu-x86_64:M::$magic:$mask:/qemu:FCP' > register" ;;
  fex) script="[ -e qemu-x86_64 ] && echo -1 > qemu-x86_64; echo 1 > FEX-x86_64; echo 1 > FEX-x86" ;;
  *) echo "usage: $0 fex|qemu"; exit 2 ;;
esac
docker run --rm --privileged --platform linux/arm64 -v /usr/bin/qemu-x86_64:/qemu:ro alpine sh -c \
  "mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc && cd /proc/sys/fs/binfmt_misc && $script && grep -l enabled FEX-x86_64 qemu-x86_64 2>/dev/null | xargs -n1 sh -c 'echo \$0 \$(head -1 \$0)'"
