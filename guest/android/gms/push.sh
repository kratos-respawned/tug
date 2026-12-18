#!/bin/sh
# Sends an FCM message to an app through the Play services stub, as FCM would deliver it. The JSON is the body of an
# FCM HTTP v1 message, bare or inside {"message": ...}: "data" reaches onMessageReceived, "notification" shows in the
# shade when the app is in the background. Usage: push.sh <adb-address> <package> '<json>'
set -eu
[ $# -eq 3 ] || { echo "usage: $0 <adb-address> <package> '<json>'" >&2; exit 2; }
adb=${ADB:-$(command -v adb || echo "$HOME/Library/Android/sdk/platform-tools/adb")}
# adb shell hands its words to Android's shell as one line, so the JSON goes in single quotes there.
message="'$(printf '%s' "$3" | sed "s/'/'\\\\''/g")'"
reply=$("$adb" -s "$1" shell am broadcast -n com.google.android.gms/dev.tug.gms.PushReceiver --es package "$2" --es message "$message" | tr -d '\r')
reason=$(printf '%s\n' "$reply" | sed -n 's/^Broadcast completed: result=[0-9-]*, data="\(.*\)"$/\1/p')
case $reply in
  *"result=0,"*) echo "$reason" ;;
  *) echo "push not sent: ${reason:-$reply}" >&2; exit 1 ;;
esac
