# The PHP an Unraid version ships, plus xz (packages), wget (the installer's downloader), procps (Unraid's update check
# counts processes with pgrep), unzip and PHP's zip extension (Unraid unpacks a language pack with unzip up to 7.1,
# with ZipArchive after), and Node with jsdom (the settings page's script runs in a browser's DOM)
ARG PHP
FROM php:${PHP}-cli
# Unraid's /bin/sh is bash
RUN apt-get update && apt-get install -y --no-install-recommends procps wget xz-utils unzip libzip-dev nodejs node-jsdom \
	&& rm -rf /var/lib/apt/lists/* && docker-php-ext-install zip > /dev/null && ln -sf bash /bin/sh
