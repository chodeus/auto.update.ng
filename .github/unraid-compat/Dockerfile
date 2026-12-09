# The PHP an Unraid version ships, plus xz (packages) and wget (the installer's downloader)
ARG PHP
FROM php:${PHP}-cli
# Unraid's /bin/sh is bash
RUN apt-get update && apt-get install -y --no-install-recommends wget xz-utils && rm -rf /var/lib/apt/lists/* \
	&& ln -sf bash /bin/sh
