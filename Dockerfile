# Chiriboga runs fully clientside; the PHP is only templating (filemtime
# cache-busting, includes, ?sets= selection), so no PHP extensions are needed
# beyond core. Alpine keeps the image small.
FROM php:8.4-fpm-alpine3.24

# nginx serves the static assets directly and hands .php off to php-fpm.
# tini reaps zombies and forwards signals to both processes.
RUN apk add --no-cache nginx tini

# Production php.ini (opcache on, display_errors off) shipped with the image.
RUN mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"

COPY docker/nginx.conf /etc/nginx/nginx.conf
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

WORKDIR /var/www/html
# images/ is dockerignored and bind mounted at runtime (see docker-compose.yml),
# so the card art stays out of the image. jquery/images/ is baked in: it is a
# small, fixed dependency of jquery-ui.css rather than game art.
COPY --chown=www-data:www-data . /var/www/html/
# docker/ has to stay in the build context for the COPYs above; keep it out of
# the web root.
RUN rm -rf /var/www/html/docker

EXPOSE 80

ENTRYPOINT ["/sbin/tini", "--", "/usr/local/bin/entrypoint.sh"]
