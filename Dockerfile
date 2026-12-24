# syntax=docker/dockerfile:1
ARG DEBIAN_SUITE=trixie
ARG GO_VERSION=1.27

FROM golang:${GO_VERSION}-${DEBIAN_SUITE} AS go-toolchain

# Compilers and PHP build helpers stay in the builder stages.
FROM debian:${DEBIAN_SUITE}-slim AS php-build-base
SHELL ["/bin/bash", "-exo", "pipefail", "-c"]
ENV PHPIZE_DEPS="autoconf dpkg-dev file g++ gcc libc-dev make pkg-config re2c" \
    PHP_INI_DIR=/usr/local/etc/php \
    PHP_CFLAGS="-fstack-protector-strong -fpic -fpie -O2 -D_LARGEFILE_SOURCE -D_FILE_OFFSET_BITS=64" \
    PHP_LDFLAGS="-Wl,-O1 -pie"
ENV PHP_CPPFLAGS="${PHP_CFLAGS}"

# Prevent distro PHP packages from introducing a second PHP ABI.
RUN printf 'Package: php*\nPin: release *\nPin-Priority: -1\n' > /etc/apt/preferences.d/no-debian-php \
    && apt-get update \
    && apt-get install -y --no-install-recommends $PHPIZE_DEPS ca-certificates curl xz-utils \
    && rm -rf /var/lib/apt/lists/*

FROM php-build-base AS php-builder
ARG PHP_MINOR=""
ARG PHP_VERSION=""
ARG PHP_SHA256=""

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gpg gpgv libargon2-dev libcurl4-openssl-dev libicu-dev libonig-dev libpq-dev \
        libreadline-dev libsodium-dev libsqlite3-dev libssl-dev libxml2-dev libzip-dev zlib1g-dev \
        libavif-dev libfreetype-dev libjpeg-dev libpng-dev libwebp-dev libxpm-dev \
    && rm -rf /var/lib/apt/lists/*

COPY --chmod=755 docker/php-helpers/docker-php-* /usr/local/bin/
COPY docker/php-helpers/LICENSE /usr/local/share/licenses/docker-php-helpers/LICENSE
RUN --mount=type=bind,source=docker/build-php.sh,target=/build-php.sh \
    bash /build-php.sh

# Independent of the PHP version and the daily runtime package refresh.
FROM php-build-base AS ffmpeg-builder
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gpg gpgv nasm libgnutls28-dev zlib1g-dev \
        libaom-dev libdav1d-dev libtheora-dev libvpx-dev libwebp-dev libx264-dev \
        libmp3lame-dev libopus-dev libvorbis-dev \
    && rm -rf /var/lib/apt/lists/*

ARG FFMPEG_VERSION=""
RUN --mount=type=bind,source=docker/build-ffmpeg.sh,target=/build-ffmpeg.sh \
    --mount=type=bind,source=docker/runtime-packages.sh,target=/runtime-packages.sh \
    bash /build-ffmpeg.sh

FROM php-builder AS frankenphp-builder
ARG FRANKENPHP_VERSION=""
ARG FRANKENPHP_REVISION=""
COPY --from=go-toolchain /usr/local/go /usr/local/go
ENV PATH="/usr/local/go/bin:${PATH}" GOTOOLCHAIN=local
RUN apt-get update \
    && apt-get install -y --no-install-recommends cmake git jq libbrotli-dev \
    && rm -rf /var/lib/apt/lists/*

RUN --mount=type=bind,source=docker/build-frankenphp.sh,target=/build-frankenphp.sh \
    --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    GOPATH=/go bash /build-frankenphp.sh

# Use the existing PHP build tree to compile PECL modules. Neither the
# compiler nor the installer's optional programs enter the runtime.
FROM php-builder AS php-extensions
ARG EXTENSIONS_REFRESH
RUN echo "${EXTENSIONS_REFRESH}" > /dev/null \
    && curl --retry 3 -fsSL \
        https://github.com/mlocati/docker-php-extension-installer/releases/latest/download/install-php-extensions \
        -o /usr/local/bin/install-php-extensions \
    && chmod 0755 /usr/local/bin/install-php-extensions \
    && DEBIAN_FRONTEND=noninteractive install-php-extensions imagick imap pdo_sqlsrv sqlsrv

RUN --mount=type=bind,source=docker/runtime-packages.sh,target=/runtime-packages.sh \
    --mount=type=bind,source=docker/package-php.sh,target=/package-php.sh \
    bash /package-php.sh

FROM php-extensions AS dev-extensions
RUN DEBIAN_FRONTEND=noninteractive install-php-extensions xdebug \
    && mkdir /out/xdebug \
    && cp --parents "$(php-config --extension-dir)/xdebug.so" "$PHP_INI_DIR"/conf.d/*xdebug*.ini /out/xdebug/

# Node serves SSR and runs SVGO. Only development needs a package manager.
FROM node:26-bookworm-slim AS node-builder
ARG REFRESH

FROM node-builder AS svgo-builder
RUN echo "${REFRESH}" > /dev/null && npm install --global svgo

FROM node-builder AS pnpm-builder
RUN echo "${REFRESH}" > /dev/null && npm install --global pnpm@11

FROM composer:2 AS composer-builder

# Start with an empty runtime stage so no builder files survive in lower layers.
FROM debian:${DEBIAN_SUITE}-slim AS base
SHELL ["/bin/bash", "-exo", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive
ARG DEBIAN_SUITE
ARG TARGETARCH

# Revalidate package indexes on every update. The locked BuildKit cache is
# shared across runtime stages for one suite and architecture, outside the image.
RUN --mount=type=cache,id=frankenphp-apt-${DEBIAN_SUITE}-${TARGETARCH},target=/var/lib/apt/lists,sharing=locked \
    printf 'Package: php*\nPin: release *\nPin-Priority: -1\n' > /etc/apt/preferences.d/no-debian-php \
    && apt-get update --error-on=any \
    && apt-get install -y --no-install-recommends ca-certificates curl

# Load the SQL Server driver from the same repository as the extension build.
COPY --link --from=php-extensions /etc/apt/sources.list.d/mssql-release.list /etc/apt/sources.list.d/
COPY --link --from=php-extensions /usr/share/keyrings/microsoft-prod.gpg /usr/share/keyrings/

# PGDG supplies both the PostgreSQL client and PHP's libpq. Fontconfig
# requires a font package, but our media jobs use no bundled font files.
RUN --mount=type=cache,id=frankenphp-apt-${DEBIAN_SUITE}-${TARGETARCH},target=/var/lib/apt/lists,sharing=locked \
    --mount=type=bind,from=php-extensions,source=/out/php-runtime-packages,target=/php-runtime-packages \
    --mount=type=bind,from=ffmpeg-builder,source=/out/ffmpeg-runtime-packages,target=/ffmpeg-runtime-packages \
    . /etc/os-release \
    && install -d -m 0755 /etc/apt/keyrings \
    && curl --retry 3 -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc -o /etc/apt/keyrings/postgresql.asc \
    && echo "0144068502a1eddd2a0280ede10ef607d1ec592ce819940991203941564e8e76  /etc/apt/keyrings/postgresql.asc" | sha256sum -c - \
    && echo "deb [signed-by=/etc/apt/keyrings/postgresql.asc] http://apt.postgresql.org/pub/repos/apt ${VERSION_CODENAME}-pgdg main" > /etc/apt/sources.list.d/pgdg.list \
    && apt-get update --error-on=any \
    && sort -u /php-runtime-packages /ffmpeg-runtime-packages \
        | ACCEPT_EULA=Y xargs -r apt-get install -y --no-install-recommends \
            -o Dpkg::Options::="--path-exclude=/usr/share/fonts/*" \
            default-mysql-client \
            gifsicle \
            jpegoptim \
            libatomic1 \
            libavif-bin \
            libbrotli1 \
            libcap2-bin \
            libpq5 \
            libstdc++6 \
            msodbcsql18 \
            optipng \
            pngquant \
            postgresql-client-17 \
            procps \
            supervisor \
    && apt-get clean \
    && rm -rf /usr/share/doc/* /usr/share/man/*

ARG PHP_VERSION
ARG FRANKENPHP_VERSION
ARG FRANKENPHP_REVISION
ARG FFMPEG_VERSION

LABEL maintainer="Clovis Muneza" \
    org.opencontainers.image.source="https://github.com/prvious/frankenphp" \
    org.opencontainers.image.php.version="${PHP_VERSION}" \
    org.opencontainers.image.frankenphp.version="${FRANKENPHP_VERSION}" \
    org.opencontainers.image.frankenphp.revision="${FRANKENPHP_REVISION}" \
    org.opencontainers.image.ffmpeg.version="${FFMPEG_VERSION}"

ENV PHP_VERSION="${PHP_VERSION}" \
    PHP_INI_DIR=/usr/local/etc/php \
    FRANKENPHP_VERSION="${FRANKENPHP_VERSION}" \
    GODEBUG=cgocheck=0 \
    XDG_CONFIG_HOME=/config \
    XDG_DATA_HOME=/data \
    SERVER_NAME=:80 \
    TZ=UTC

COPY --link --from=php-extensions /out/php/ /
COPY --link --chmod=755 docker/docker-php-entrypoint /usr/local/bin/docker-php-entrypoint

# Grant the bind capability in the same layer as the server binary.
RUN --mount=type=bind,from=frankenphp-builder,source=/out/frankenphp,target=/frankenphp-build \
    cp -a /frankenphp-build/. / \
    && ldconfig \
    && setcap cap_net_bind_service=+ep /usr/local/bin/frankenphp

# Spatie Media Library expects /usr/bin/ffmpeg and /usr/bin/ffprobe.
COPY --link --from=ffmpeg-builder /out/ffmpeg/ /

# Install the compiled artifacts before changing the daily cache key.
# A package refresh can then reuse their layers even if the builder trees
# have already been evicted.
ARG REFRESH
RUN --mount=type=cache,id=frankenphp-apt-${DEBIAN_SUITE}-${TARGETARCH},target=/var/lib/apt/lists,sharing=locked \
    echo "${REFRESH}" > /dev/null \
    && apt-get update --error-on=any \
    && ACCEPT_EULA=Y apt-get upgrade -y --with-new-pkgs --no-install-recommends \
        -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" \
        -o Dpkg::Options::="--path-exclude=/usr/share/fonts/*" \
    && apt-get clean \
    && php --version \
    && frankenphp version

COPY --link --chmod=755 ./usr/local/bin/* /usr/local/bin/
COPY --link --from=node-builder /usr/local/bin/node /usr/local/bin/node
COPY --link --from=svgo-builder /usr/local/lib/node_modules/svgo /usr/local/lib/node_modules/svgo

ARG WWWGROUP=1000
ARG WWWUSER=1000
ARG USER=deploy

RUN ln -s ../lib/node_modules/svgo/bin/svgo.js /usr/local/bin/svgo \
    && groupadd --non-unique -g "${WWWGROUP}" "${USER}" \
    && useradd -m --no-user-group -o -g "${WWWGROUP}" -u "${WWWUSER}" -s /bin/bash "${USER}" \
    && install -d -o "${USER}" -g "${USER}" "/home/${USER}/.config" "/home/${USER}/.config/psysh" \
        /data /data/caddy /config /config/caddy \
    && chown -R "${USER}:${USER}" /app

WORKDIR /app
EXPOSE 80 443 443/udp 2019
HEALTHCHECK CMD curl -fsS http://localhost:2019/metrics || exit 1
ENTRYPOINT ["docker-php-entrypoint"]
CMD ["--config", "/etc/frankenphp/Caddyfile", "--adapter", "caddyfile"]

FROM base AS dev

ENV pnpm_config_store_dir=/home/${USER}/.pnpm-store
RUN --mount=type=cache,id=frankenphp-apt-${DEBIAN_SUITE}-${TARGETARCH},target=/var/lib/apt/lists,sharing=locked \
    apt-get update --error-on=any \
    && apt-get install -y --no-install-recommends git unzip \
    && apt-get clean \
    && cp "$PHP_INI_DIR/php.ini-development" "$PHP_INI_DIR/php.ini" \
    && install -d -o "${USER}" -g "${USER}" "$pnpm_config_store_dir" \
    && ln -s ../lib/node_modules/pnpm/bin/pnpm.mjs /usr/local/bin/pnpm \
    && ln -s ../lib/node_modules/pnpm/bin/pnpx.mjs /usr/local/bin/pnpx

COPY --link --from=dev-extensions /out/xdebug/ /
COPY --link --from=composer-builder --chmod=755 /usr/bin/composer /usr/bin/composer
COPY --link --from=pnpm-builder /usr/local/lib/node_modules/pnpm /usr/local/lib/node_modules/pnpm
USER ${USER}

FROM base AS prod

# Production PHP defaults, read by conf.d/10-production.ini. An app overrides any
# of them by setting the variable on its container. The names follow the
# serversideup/php images.
ENV PHP_OPCACHE_ENABLE=1 \
    PHP_OPCACHE_MEMORY_CONSUMPTION=256 \
    PHP_OPCACHE_INTERNED_STRINGS_BUFFER=32 \
    PHP_OPCACHE_MAX_ACCELERATED_FILES=32531 \
    PHP_OPCACHE_VALIDATE_TIMESTAMPS=0 \
    PHP_OPCACHE_REVALIDATE_FREQ=2 \
    PHP_REALPATH_CACHE_SIZE=4096K \
    PHP_REALPATH_CACHE_TTL=600 \
    PHP_SESSION_UPLOAD_PROGRESS_ENABLED=0

# Use production PHP configuration
RUN cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"

COPY --link ./usr/local/etc/php/conf.d/10-production.ini /usr/local/etc/php/conf.d/10-production.ini

USER ${USER}
