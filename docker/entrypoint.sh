#!/bin/sh
# Run php-fpm and nginx side by side; if either exits, exit the container so
# the restart policy can bring it back rather than serving a half-dead app.
set -e

php-fpm -F &
nginx -g 'daemon off;' &

wait -n
exit $?
