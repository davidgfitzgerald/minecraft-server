# Monitor sidecar image: docker:cli with curl baked in at BUILD time.
#
# The stock docker:cli image has no curl, and installing it at container start
# (`apk add` in monitor.sh) raced the rest of the stack coming up — when the
# container booted before the network was ready the install silently failed and
# the healthchecks.io ping went dark while the server was fine (2026-08-09:
# 41h of phantom "down"). Baking it here moves the install to build time on the
# host, where a failure is loud and blocks `docker compose up`; at runtime curl
# simply always exists. monitor.sh's boot-time `apk add` remains as a no-op
# fallback (curl is already present), and its wget fallback stays as belt-and-braces.
#
# Built automatically by `docker compose up`/`build` (the monitor service uses `build:`).
FROM docker:cli
RUN apk add --no-cache curl
