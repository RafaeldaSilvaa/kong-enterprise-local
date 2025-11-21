#!/usr/bin/env sh
# minimal wait-for-it: wait until $1 (host:port) is available
HOSTPORT="$1"
shift

echo "Waiting for ${HOSTPORT}..."
while ! nc -z $(echo $HOSTPORT | cut -d: -f1) $(echo $HOSTPORT | cut -d: -f2); do
  sleep 1
done
exec "$@"
