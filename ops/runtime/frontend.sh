#!/bin/sh
set -eu
: "${EIGHTD_BACKEND_ORIGIN:?Set the backend service origin}"
: "${EIGHTD_DEMO_AUTH_HEADER:?Set the demo-only auth header}"
envsubst '${EIGHTD_BACKEND_ORIGIN} ${EIGHTD_DEMO_AUTH_HEADER}' \
    < /etc/nginx/templates/default.conf.template > /etc/nginx/conf.d/default.conf
exec nginx -g 'daemon off;'
