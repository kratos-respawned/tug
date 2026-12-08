# tug-gui-test: the apps Phase 3's gate opens as Mac windows.
# mpv and ffmpeg play and make the video for the phase 5 gate; wl-clipboard copies from a script.
# docker build -t tug-gui-test trial/gui
FROM debian:trixie AS bench
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev libwayland-dev wayland-protocols pkgconf
COPY tug-gui-bench.c /src/
RUN cd /src \
 && wayland-scanner client-header /usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml xdg-shell-client-protocol.h \
 && wayland-scanner private-code /usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml xdg-shell-protocol.c \
 && gcc -O2 -I. -o tug-gui-bench tug-gui-bench.c xdg-shell-protocol.c $(pkgconf --cflags --libs wayland-client)

FROM debian:trixie
ENV LANG=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends \
      foot gtk-4-examples qt6-base-examples qt6-wayland xterm firefox-esr mesa-utils libgl1-mesa-dri mpv ffmpeg wl-clipboard \
      fonts-dejavu fonts-noto-cjk adwaita-icon-theme librsvg2-common ca-certificates curl \
      gedit python3-gi gir1.2-gtk-4.0 \
 && curl -fsSL -o /tmp/code.deb "https://update.code.visualstudio.com/latest/linux-deb-arm64/stable" \
 && apt-get install -y --no-install-recommends /tmp/code.deb \
 && rm -rf /tmp/code.deb /var/lib/apt/lists/*
COPY --from=bench /src/tug-gui-bench /usr/local/bin/
