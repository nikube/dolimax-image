# syntax=docker/dockerfile:1
# dolimax — Dolibarr from git (any tag or branch, any repo) on a PHP + Apache runtime
# equivalent to the official dolibarr/dolibarr image (same entrypoint), made configurable:
#   DOLI_INIT_DEMO_REALISTIC=1          realistic demo company on first boot
#   DOLI_EXTRA_MODULES=<spec>,...       modules installed through DMM on every boot
#                                       (hub name, owner/repo, git URL, spec@ref)
#   DOLI_ACTIVATE_MODULES=modX,modY     core/custom modules activated on every boot
#   DOLI_GITHUB_TOKEN=...               token handed to DMM for private repos
#   DOLI_CRON_KEY=...                   stored as CRON_KEY once modCron exists
#   DOLI_PHP_INI="k = v\nk = v"          extra php.ini lines (the official PHP_INI_* cover
#                                       memory/upload/post/timezone/allow_url_fopen only)
# DMM (DoliModuleManager) is baked in and seeded into custom/ on first boot.
#   docker build --build-arg DOLI_REF=22.0.5 .
#   docker build --build-arg DOLI_REPO=nikube/dolibarr --build-arg DOLI_REF=nikubepack .

# Runtime built here on the official PHP image, no longer on dolibarr/dolibarr, so a PHP
# security release only needs a rebuild. The minor tag floats: every build takes the latest patch.
# PHP_VERSION follows the official image of each Dolibarr major (the max its CI tests):
# 21 = 8.3, 22 and 23 = 8.4, 24 and develop = 8.5; the CI matrix passes it.
# The layers below mirror images/<version>/Dockerfile of Dolibarr/dolibarr-docker (7172183),
# and runtime/ holds its docker-run.sh and docker-init.php unchanged: diff against upstream
# from time to time, its fixes no longer come by themselves.
ARG PHP_VERSION=8.5
FROM php:${PHP_VERSION}-apache-bookworm

# Dolibarr sources: a tag, a branch or a commit sha of DOLI_REPO.
ARG DOLI_REPO=Dolibarr/dolibarr
ARG DOLI_REF=24.0.4
# Git ref of nikube/DMM to bake (tag or branch): a release tag, bumped with each DMM release.
ARG DMM_REF=v2.3.1

# Defaults read by docker-run.sh (DOLI_VERSION is set by docker-dolimax.sh from the sources).
ENV DOLI_VERSION_FOR_INIT_DEMO=24.0 \
    DOLI_INSTALL_AUTO=1 \
    DOLI_PROD=1 \
    DOLI_DB_TYPE=mysqli \
    DOLI_DB_HOST=mysql \
    DOLI_DB_HOST_PORT=3306 \
    DOLI_DB_NAME=dolidb \
    DOLI_DB_SSL=false \
    DOLI_URL_ROOT=http://localhost \
    DOLI_AUTH=dolibarr \
    DOLI_LDAP_HOST=127.0.0.1 \
    DOLI_LDAP_PORT=389 \
    DOLI_LDAP_VERSION=3 \
    DOLI_LDAP_SERVER_TYPE=openldap \
    DOLI_LDAP_LOGIN_ATTRIBUTE=uid \
    DOLI_LDAP_DN=ou=users,dc=my-domain,dc=com \
    DOLI_LDAP_FILTER= \
    DOLI_LDAP_BIND_DN= \
    DOLI_LDAP_BIND_PASS= \
    DOLI_LDAP_DEBUG=false \
    DOLI_CRON=0 \
    WWW_USER_ID=33 \
    WWW_GROUP_ID=33 \
    PHP_INI_DATE_TIMEZONE=UTC \
    PHP_INI_MEMORY_LIMIT=256M \
    PHP_INI_UPLOAD_MAX_FILESIZE=20M \
    PHP_INI_POST_MAX_SIZE=22M \
    PHP_INI_ALLOW_URL_FOPEN=0

# PostgreSQL client from pgdg: bookworm ships 15 and pg_dump refuses a newer server.
ARG PG_MAJOR=18
# poppler-utils (pdftotext): PortalReturn reads the customers' return forms with it; shell_exec is disabled
# in this image but exec() is not, which is what the module uses.
RUN mkdir -p /etc/apt/keyrings \
 && curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc -o /etc/apt/keyrings/pgdg.asc \
 && echo "deb [signed-by=/etc/apt/keyrings/pgdg.asc] https://apt.postgresql.org/pub/repos/apt bookworm-pgdg main" > /etc/apt/sources.list.d/pgdg.list \
 && apt-get update \
 && apt-get dist-upgrade -y \
 && apt-get install -y --no-install-recommends \
        libc-client-dev libfreetype6-dev libjpeg62-turbo-dev libkrb5-dev libldap2-dev libldap-common \
        libpng-dev libpq-dev libxml2-dev libzip-dev libtidy-dev \
        default-mysql-client postgresql-client-${PG_MAJOR} vim-tiny cron poppler-utils \
 && rm -rf /var/lib/apt/lists/*
# ftp: Dolibarr FTP module + EDI/backup flows; bcmath: several modules assume it.
# As upstream: OPcache is built into PHP from 8.5, IMAP moved to PECL in 8.4.
RUN docker-php-ext-configure gd --with-freetype --with-jpeg \
 && docker-php-ext-configure pgsql -with-pgsql \
 && docker-php-ext-configure ldap --with-libdir=lib/$(gcc -dumpmachine)/ \
 && docker-php-ext-install -j$(nproc) calendar intl mysqli pdo_mysql gd soap zip tidy \
        pdo_pgsql pgsql ldap ftp bcmath \
 && if php -r 'exit(PHP_VERSION_ID < 80500 ? 0 : 1);'; then docker-php-ext-install -j$(nproc) opcache; fi \
 && if php -r 'exit(PHP_VERSION_ID >= 80400 ? 0 : 1);'; then \
        pecl install --configureoptions 'with-kerberos="yes" with-imap-ssl="yes"' imap-1.0.3 \
        && docker-php-ext-enable imap; \
    else \
        docker-php-ext-configure imap --with-kerberos --with-imap-ssl \
        && docker-php-ext-install imap; \
    fi \
 && mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
 && sed -i 's/expose_php = On/expose_php = Off/' "$PHP_INI_DIR/php.ini"

# Safe Apache defaults, as upstream.
RUN a2disconf serve-cgi-bin \
 && a2dismod status \
 && a2dismod -f alias autoindex \
 && sed -i -e 's/^\(ServerSignature On\)$/#\1/' -e 's/^#\(ServerSignature Off\)$/\1/' -e 's/^\(ServerTokens\) OS$/\1 Prod/' \
        /etc/apache2/conf-available/security.conf

# docker-run.sh reaches the installer through /var/www/htdocs.
RUN ln -s /var/www/html /var/www/htdocs \
 && mkdir -p /var/www/documents /var/www/html/custom /var/www/scripts \
 && chown www-data:www-data /var/www/documents /var/www/html/custom
COPY runtime/docker-init.php /var/www/scripts/
COPY --chmod=755 runtime/docker-run.sh /usr/local/bin/
EXPOSE 80
VOLUME /var/www/documents
VOLUME /var/www/html/custom

# Private ERP: nothing to index. Refuse the usual AI/SEO crawlers and tell the rest not to index.
COPY block-bots.conf /etc/apache2/conf-enabled/block-bots.conf
RUN a2enmod headers

# A Dolibarr page asks for ~30 files at once and each connection holds a prefork worker.
# With the default pool (5 spare), the first page after a quiet period waits ~4 s while
# Apache forks one worker after the other; measured 0.9 s with 30 spare (~110 MB in all).
RUN sed -i -E 's/^(\s*StartServers\s+).*/\130/; s/^(\s*MinSpareServers\s+).*/\130/; s/^(\s*MaxSpareServers\s+).*/\140/' /etc/apache2/mods-available/mpm_prefork.conf \
 && grep -qE '^\s*MinSpareServers\s+30$' /etc/apache2/mods-available/mpm_prefork.conf && apache2ctl -t

COPY generate-demo.php activate-modules.php set-cron-key.php /opt/dolimax-install/
# Backports of upstream fixes (see each file's header), applied when they fit the ref and skipped otherwise
# (older code, or already merged upstream as on develop).
COPY patches/ /opt/dolimax-patches/

# Replace the base image's Dolibarr with the requested ref (custom/ stays: it is a volume).
# The version is read from the sources and handed to docker-run.sh by the wrapper,
# which compares it with the database version to decide on a migration.
RUN <<'EOF'
set -eux
mkdir /tmp/src /tmp/dmm
curl -fsSL "https://codeload.github.com/${DOLI_REPO}/tar.gz/${DOLI_REF}" | tar -xz -C /tmp/src --strip-components=1
for p in /opt/dolimax-patches/*.patch; do
	if patch -p1 -d /tmp/src --forward --dry-run -s < "$p" > /dev/null 2>&1; then
		patch -p1 -d /tmp/src --forward -s < "$p"
		echo "dolimax patch applied: $(basename "$p")" | tee -a /etc/dolimax-patches
	else
		echo "dolimax patch skipped: $(basename "$p")"
	fi
done
touch /etc/dolimax-patches
chmod -R u+w /var/www/html
find /var/www/html -mindepth 1 -maxdepth 1 ! -name custom -exec rm -rf {} +
cp -r /tmp/src/htdocs/. /var/www/html/
cp -r /tmp/src/scripts /var/www/
# A fork branch may ship its own generate-demo.php: keep it (no clobber).
cp -n /opt/dolimax-install/*.php /var/www/html/install/

if [ -f /var/www/html/version.inc.php ]; then
	php -r 'require "/var/www/html/version.inc.php"; echo DOL_VERSION;' > /etc/dolimax-doli-version
else
	sed -n "s/.*define('DOL_VERSION', *'\([^']*\)').*/\1/p" /var/www/html/filefunc.inc.php | head -1 > /etc/dolimax-doli-version
fi
grep -q '^[0-9]' /etc/dolimax-doli-version

curl -fsSL "https://codeload.github.com/nikube/DMM/tar.gz/${DMM_REF}" | tar -xz -C /tmp/dmm --strip-components=1
mkdir -p /opt/extra-custom
mv /tmp/dmm/dolimodulemanager /opt/extra-custom/dolimodulemanager

# /var/www/scripts stays root: docker-run.sh runs before-starting.d/* as root at each start,
# so www-data must not be able to write there.
chown -R www-data:www-data /var/www/html /opt/extra-custom
chmod -R u-w /var/www/html
rm -rf /tmp/src /tmp/dmm /opt/dolimax-install /opt/dolimax-patches
EOF

COPY docker-dolimax.sh /usr/local/bin/docker-dolimax.sh
RUN chmod +x /usr/local/bin/docker-dolimax.sh

# Generic demo dump of the official image is off: the realistic generator replaces it.
ENV DOLI_INIT_DEMO=0

ENTRYPOINT ["docker-dolimax.sh"]
# Overriding ENTRYPOINT resets CMD — restore the base image's.
CMD ["apache2-foreground"]
