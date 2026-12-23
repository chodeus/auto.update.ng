# The PHP an Unraid version ships, plus what the tests call: xz, wget (the installer), procps (pgrep), unzip and PHP's
# zip (language packs: unzip to Unraid 7.1, ZipArchive after), and Node with jsdom (the page's script in a browser's DOM)
# php_image.sh gives its name
ARG PHP_IMAGE
FROM ${PHP_IMAGE}
# Unraid's /bin/sh is bash
RUN apt-get update && apt-get install -y --no-install-recommends procps wget xz-utils unzip libzip-dev nodejs node-jsdom \
	&& rm -rf /var/lib/apt/lists/* && docker-php-ext-install zip > /dev/null && ln -sf bash /bin/sh
