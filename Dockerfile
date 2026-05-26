# syntax=docker/dockerfile:1.6

# ---------- Stage 1: builder ----------
FROM php:8.4-fpm-alpine3.22 AS builder

ENV COMPOSER_ALLOW_SUPERUSER=1 \
    COMPOSER_NO_INTERACTION=1 \
    COMPOSER_HOME=/tmp/composer

RUN apk add --no-cache --virtual .build-deps \
        $PHPIZE_DEPS \
        oniguruma-dev \
        libzip-dev \
        zlib-dev \
    && docker-php-ext-install -j"$(nproc)" \
        pdo \
        pdo_mysql \
        bcmath \
        opcache \
    && apk del .build-deps

COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html

COPY composer.json composer.lock ./

RUN --mount=type=cache,target=/tmp/composer/cache \
    composer install \
        --no-dev \
        --no-scripts \
        --no-autoloader \
        --prefer-dist

COPY . .

RUN composer dump-autoload --optimize --classmap-authoritative \
    && rm -rf /tmp/composer


# ---------- Stage 2: runtime ----------
FROM php:8.4-fpm-alpine3.22 AS runtime

RUN apk add --no-cache \
        fcgi \
        tini \
    && apk add --no-cache --virtual .build-deps $PHPIZE_DEPS \
    && docker-php-ext-install -j"$(nproc)" \
        pdo \
        pdo_mysql \
        opcache \
    && apk del .build-deps \
    && rm -rf /var/cache/apk/* /tmp/* /usr/src/php.tar.xz

COPY docker/php/opcache.ini       /usr/local/etc/php/conf.d/opcache.ini
COPY docker/php/production.ini    /usr/local/etc/php/conf.d/production.ini
COPY docker/php-fpm/zz-docker.conf /usr/local/etc/php-fpm.d/zz-docker.conf

WORKDIR /var/www/html

COPY --from=builder --chown=www-data:www-data /var/www/html /var/www/html

RUN mkdir -p \
        /var/www/html/storage/framework/cache \
        /var/www/html/storage/framework/sessions \
        /var/www/html/storage/framework/views \
        /var/www/html/storage/logs \
        /var/www/html/bootstrap/cache \
    && chown -R www-data:www-data \
        /var/www/html/storage \
        /var/www/html/bootstrap/cache \
    && chmod -R ug+rwX \
        /var/www/html/storage \
        /var/www/html/bootstrap/cache

USER www-data

EXPOSE 9000

HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
    CMD SCRIPT_NAME=/fpm-ping \
        SCRIPT_FILENAME=/fpm-ping \
        REQUEST_METHOD=GET \
        cgi-fcgi -bind -connect 127.0.0.1:9000 | grep -q "pong" || exit 1

ENTRYPOINT ["/sbin/tini", "--"]
CMD ["php-fpm", "-F"]
