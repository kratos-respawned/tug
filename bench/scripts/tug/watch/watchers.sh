#!/bin/sh
# Runs in the container: every watcher on /w, each appending to its own log in /ack.
cd /ack
node /ack-tools/ack.js recursive /w recursive.log &
node /ack-tools/ack.js flat /w flat.log &
node /ack-tools/ack.js chokidar /w chokidar.log &
inotifywait -m -r -q --format '%e %w%f' /w > inotify.log &
nodemon -q -w /w -e txt,js -x 'echo started >> /ack/nodemon.log; sleep 1000' &
wait
