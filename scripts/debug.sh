#!/usr/bin/env bash
# Development helper: send a debug command to a running Cachalot with debugHooks enabled.
#   scripts/debug.sh down|up|conversation-on|conversation-off
osascript -l JavaScript -e "ObjC.import('Foundation'); \$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('com.chdominguez.Cachalot.debug', '$1', \$(), true)" >/dev/null
