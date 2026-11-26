FROM alpine/git@sha256:29cff25811f790b9f72fc266bf8009a5a911714c0e03c31c47339c50909d9aef
RUN apk add --no-cache git-daemon && git config --system --add safe.directory /git/eightd && git config --system --add safe.directory /git/eightd/.git
