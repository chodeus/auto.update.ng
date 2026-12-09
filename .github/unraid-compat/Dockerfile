# The PHP an Unraid version ships, plus xz (packages), wget (the installer's downloader) and procps (Unraid's update
# check counts processes with pgrep)
ARG PHP
FROM php:${PHP}-cli
# Unraid's /bin/sh is bash
RUN apt-get update && apt-get install -y --no-install-recommends procps wget xz-utils && rm -rf /var/lib/apt/lists/* \
	&& ln -sf bash /bin/sh
