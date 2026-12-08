#!/bin/bash
# Toglie il driver audio EQPec (BlackHole resta). Chiede la password del Mac.
echo "Tolgo il driver audio EQPec. Scrivi la password del Mac (non si vede mentre scrivi) e premi Invio."
sudo rm -rf "/Library/Audio/Plug-Ins/HAL/EQPec.driver"
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || sudo killall coreaudiod
echo "Fatto: driver EQPec tolto. Puoi chiudere questa finestra."
