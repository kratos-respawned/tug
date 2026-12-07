ARG IMAGE
FROM ${IMAGE}
ARG USER
RUN apk add --no-cache openrc sudo \
 && adduser -D -u 1000 -s /bin/sh "$USER" \
 && echo "$USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/tug \
 && chmod 440 /etc/sudoers.d/tug \
 && sed -i 's/^#\?rc_sys=.*/rc_sys="docker"/' /etc/rc.conf \
 && printf '::sysinit:/sbin/openrc sysinit\n::sysinit:/sbin/openrc boot\n::wait:/sbin/openrc default\n::shutdown:/sbin/openrc shutdown\n' > /etc/inittab
