#!/bin/sh
# KPM can call this on install failure and during an upgrade.
# NEVER remove KOReader, user books, license, shared plugins or active Shield here.
printf '%s\n' 'DCPRO: removing only KPM package registration/cache; installed ecosystem is retained.'
exit 0
