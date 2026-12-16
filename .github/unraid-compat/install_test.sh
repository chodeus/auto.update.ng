#!/bin/bash
# Auto Update NG through a real Unraid webGUI's plugin installer: install, the Plugins page's update over main's build,
# reboot, remove, failures and min. Usage: install_test.sh <webgui-tree> <unraid-version> <checkout of main>
# shellcheck disable=SC2015  # the last link of each chain is fail, which exits
set -u
version=$2; repo=$(pwd)
# It replaces system files and only its own server may answer a download: a fresh Docker container with no network
# (loopback alone), never a host
if [ ! -f /.dockerenv ] || [ -e /etc/unraid-version ] || [ -d /boot/config ] || [ "$(ls /sys/class/net 2>/dev/null)" != lo ]; then
	echo 'Refusing to run outside a fresh Docker container with no network' >&2; exit 2
fi
name=auto.update.ng
docroot=/usr/local/emhttp
flash=/boot/config/plugins/$name
live=$docroot/plugins/$name
manifest=/boot/config/plugins/$name.plg
work=$(mktemp -d) || exit 2
fail() { echo "FAILED [Unraid $version]: $*"; exit 1; }
previous=$(cd "$3" 2>/dev/null && pwd) && [ -f "$previous/pkg_build.sh" ] || fail "no checkout of main with pkg_build.sh at $3"

# Unraid's /usr/local/emhttp from the webGUI checkout, and the folders its installer keeps state in
[ -f "$1/emhttp/plugins/dynamix.plugin.manager/scripts/plugin" ] || fail "no Unraid plugin installer under $1"
mkdir -p $docroot /var/local/emhttp /boot/config/plugins-error /var/log/plugins /var/log/packages /tmp/plugins \
	&& cp -a "$1/emhttp/." $docroot/ && printf 'csrf_token="compat-test-token"\n' > /var/local/emhttp/var.ini \
	|| fail 'could not lay out the Unraid folders'
# Unraid's hooks and scripts run as #!/usr/bin/php
ln -sf "$(command -v php)" /usr/bin/php
plugin() { php "$docroot/plugins/dynamix.plugin.manager/scripts/plugin" "$@"; }

# Slackware's package tools, as they work: the record lists the package's files; an upgrade drops the older version's
# record and the files only it had; removepkg takes the listed files and the folders they leave empty.
cat > /sbin/upgradepkg <<'STUB'
#!/bin/bash
for pkg; do :; done
new=$(basename "$pkg" .txz); list=$(mktemp)
tar -xJf "$pkg" -C / && tar -tJf "$pkg" > "$list" || exit 1
for record in /var/log/packages/*; do
	old=$(basename "$record")
	[ -f "$record" ] && [ "${old%-*-*-*}" = "${new%-*-*-*}" ] && [ "$old" != "$new" ] || continue
	grep -v '/$' "$record" | grep -vxFf "$list" | while IFS= read -r f; do rm -f "/$f"; done
	rm -f "$record"
done
mv "$list" "/var/log/packages/$new"
STUB
cat > /sbin/removepkg <<'STUB'
#!/bin/bash
record=/var/log/packages/$1
[ -f "$record" ] || exit 1
grep -v '/$' "$record" | while IFS= read -r f; do rm -f "/$f"; done
grep '/$' "$record" | sort -r | while IFS= read -r d; do rmdir "/$d" 2>/dev/null; done
rm -f "$record"
STUB
chmod +x /sbin/upgradepkg /sbin/removepkg
# Unraid's own update_cron, which takes the cron files of each plugin in /var/log/plugins; crontab stands in for cron itself,
# in the forms update_cron and the .plg use
[ -f "$1/sbin/update_cron" ] && mkdir -p /etc/cron.d && install -m 755 "$1/sbin/update_cron" /usr/local/sbin/update_cron \
	|| fail 'update_cron did not install'
cat > /usr/bin/crontab <<'STUB'
#!/bin/bash
[ "$#:$1:$2:$3" = '3:-c:/etc/cron.d:-' ] && { cat > /etc/cron.d/root; exit; }
[ "$#:$1:$2:$3" = '3:-c:/etc/cron.d:-l' ] && [ -f /etc/cron.d/root ] && { cat /etc/cron.d/root; exit; }
[ "$#:$1:$2:$3" = '3:-c:/etc/cron.d:-d' ] && { rm -f /etc/cron.d/root; exit; }
echo "crontab UNKNOWN $*" >&2; exit 1
STUB
chmod +x /usr/bin/crontab

build() { # build <source tree> <version> <branch>: the .plg and package as the release workflow makes them, in $work/<version>,
	# with the pluginURL and package URL moved to $server
	local dir="$work/$2"
	mkdir -p "$dir" && cp -R "$1/src" "$1/$name.plg" "$1/pkg_build.sh" "$dir/" \
		&& (cd "$dir" && bash pkg_build.sh --version "$2" --branch "$3" >/dev/null) || fail "package build of $2"
	sed -i -e "s|https://raw\.githubusercontent\.com/chodeus/$name/[a-z]*/|$server/|" \
		-e "s|https://github\.com/chodeus/$name/releases/download/v&version;/|$server/|" "$dir/$name.plg" \
		&& [ "$(grep -cE "ENTITY pluginURL \"$server/$name.plg\"|<URL>$server/&package;.txz</URL>" "$dir/$name.plg")" = 2 ] \
		|| fail "$2: the .plg's pluginURL or package URL is in a form build() does not move"
}
# GitHub for the Plugins page's update: it serves what $web holds
server=http://127.0.0.1:8080; web=$work/web
mkdir -p "$web" && { php -n -S 127.0.0.1:8080 -t "$web" > "$work/web.log" 2>&1 & }
for _ in $(seq 100); do curl -s -o /dev/null $server/ && break; sleep 0.1; done
old=2026.01.01; new=2099.01.01
build "$previous" $old main; build "$repo" $new beta
min=$(grep -o '<PLUGIN [^>]*min="[^"]*"' "$work/$new/$name.plg" | sed 's/.*min="//; s/"$//')
[ -n "$min" ] || fail 'the .plg names no min version'

set_version() { printf 'version="%s"\n' "$1" > /etc/unraid-version; }
reset() {
	rm -rf "$flash" "$live" "$manifest" /var/log/plugins/$name.plg /var/log/packages/$name-*
	mkdir -p "$flash"
}
install() { # install <version> <log>: the .plg with its package already on the flash, as a boot or a cached download has it
	cp "$work/$1/dist/$name-$1-noarch-1.txz" "$flash/"
	plugin install "$work/$1/$name.plg" > "$work/$2.log" 2>&1 || { cat "$work/$2.log"; fail "$2: install of $1 refused"; }
}
installed() { # installed <version> <step>: its files are live, its package is recorded and kept, its manifest registered
	local pkg=$name-$1-noarch-1 x=$work/unpacked differ
	rm -rf "$x" && mkdir "$x" && tar -xJf "$work/$1/dist/$pkg.txz" -C "$x" || fail "$2: unpack $1"
	differ=$(cd "$x" && find . -type f | while IFS= read -r f; do cmp -s "$f" "/$f" || echo "${f#.}"; done)
	[ -z "$differ" ] || fail "$2: files not as $1 ships them: $(echo "$differ" | head -c 300)"
	[ -e "/var/log/packages/$pkg" ] || fail "$2: no package record for $1"
	[ -f "$flash/$pkg.txz" ] || fail "$2: the archive the next boot installs $1 from is not on the flash"
	[ -L /var/log/plugins/$name.plg ] && grep -q "ENTITY version \"$1\"" "$manifest" || fail "$2: $1 is not the registered manifest"
}
saved_config() { # what a user has saved in the plugin's flash folder, a sub-folder included
	mkdir -p "$flash/sub" && printf 'key="value"\n' > "$flash/settings.cfg" && printf 'x\n' > "$flash/sub/file" || fail 'saved_config'
}
config_sums() { (cd "$flash" && find . -type f ! -name "$name-*.txz" -print0 | sort -z | xargs -0 md5sum); }
boot() { # boot <step>: what a reboot does to the plugin: its folder, package record and registration, all in RAM, are gone,
	# and the registered manifest installs again from the flash alone
	rm -rf "$live" /var/log/packages/$name-* /var/log/plugins/$name.plg
	plugin install "$manifest" > "$work/$1.log" 2>&1 || { cat "$work/$1.log"; fail "$1: reinstall at boot refused"; }
}
refused() { # refused <step> <text>: installing the new version over the old one fails with <text>, and the old one stays whole
	plugin install "$work/$new/$name.plg" > "$work/$1.log" 2>&1 && fail "$1: install reported success"
	grep -q "$2" "$work/$1.log" || { cat "$work/$1.log"; fail "$1: refused without '$2'"; }
	installed $old "$1"
	[ "$(config_sums)" = "$before" ] || fail "$1: saved files changed"
}
back_at_boot() { # back_at_boot <step>: the next boot brings the old version back, with what the user saved
	boot "$1-boot"; installed $old "$1-boot"
	[ "$(config_sums)" = "$before" ] || fail "$1-boot: saved files changed"
}
set_version "$version"

# A fresh install
reset; install $new fresh; installed $new fresh

# The Plugins page's check and update over main's build download the new version, keep what the user saved, byte for
# byte, and drop the previous package
reset; install $old previous; installed $old previous; saved_config; before=$(config_sums)
cp "$work/$new/$name.plg" "$work/$new/dist/$name-$new-noarch-1.txz" "$web/"
for step in check update; do
	plugin $step $name.plg > "$work/$step.log" 2>&1 || { cat "$work/$step.log"; fail "upgrade: $step refused"; }
done
rm -f "$web"/*; installed $new upgrade
[ "$(config_sums)" = "$before" ] || fail 'upgrade: saved files changed'
[ ! -e "$flash/$name-$old-noarch-1.txz" ] || fail 'upgrade: previous archive left on the flash'
[ ! -e "/var/log/packages/$name-$old-noarch-1" ] || fail 'upgrade: previous package record left'

# A reboot after the upgrade brings back the new version from its archive
boot boot; installed $new boot
[ "$(config_sums)" = "$before" ] || fail 'boot: saved files changed'

# A saved schedule after a boot: rc.local's notify cron-init runs update_cron before any plugin is linked again, which
# leaves its line out; its own install adds the line once, and the next update_cron keeps it once
job="0 3 * * * $live/scripts/update_plugins > /dev/null 2>&1"; other='*/5 * * * * /usr/local/sbin/other > /dev/null 2>&1'
printf '# Auto Update NG, from its settings\n%s\n' "$job" > "$flash/plugins.cron" && mkdir -p /boot/config/plugins/other \
	&& printf '%s\n' "$other" > /boot/config/plugins/other/other.cron && ln -s /boot/config/plugins/other.plg /var/log/plugins/other.plg \
	|| fail 'cron: no cron files'
rm -rf "$live" /var/log/packages/$name-* /var/log/plugins/$name.plg && /usr/local/sbin/update_cron || fail 'cron: update_cron before the install'
[ "$(cat /etc/cron.d/root)" = "$other" ] || fail "cron: before the install the crontab holds '$(cat /etc/cron.d/root)'"
plugin install "$manifest" > "$work/cron.log" 2>&1 || { cat "$work/cron.log"; fail 'cron: reinstall at boot refused'; }
installed $new cron
[ "$(cat /etc/cron.d/root)" = "$other"$'\n'"$job" ] || fail "cron: after the install the crontab holds '$(cat /etc/cron.d/root)'"
/usr/local/sbin/update_cron && [ "$(grep -cxF "$job" /etc/cron.d/root)" = 1 ] || fail "cron: after update_cron the crontab holds '$(cat /etc/cron.d/root)'"

# Removal leaves nothing, a file the package did not ship included, nor a line in the crontab
printf 'x' > "$live/not-from-the-package"
plugin remove $name.plg > "$work/remove.log" 2>&1 || { cat "$work/remove.log"; fail 'remove: refused'; }
[ ! -e "$live" ] && [ ! -e "$flash" ] && [ ! -e /var/log/plugins/$name.plg ] && [ ! -e "$manifest" ] || fail 'remove: files left behind'
[ "$(cat /etc/cron.d/root)" = "$other" ] || fail "remove: the crontab holds '$(cat /etc/cron.d/root)'"
rm -r /var/log/plugins/other.plg /boot/config/plugins/other
ls /var/log/packages/$name-* >/dev/null 2>&1 && fail 'remove: package record left'

# A download that fails (the server no longer has it) leaves the running install, what the user saved, and a boot that
# brings it back
reset; install $old previous2; saved_config; before=$(config_sums)
refused download 'download failure'; back_at_boot download

# So does an upgradepkg that fails
reset; install $old previous3; saved_config; before=$(config_sums)
cp "$work/$new/dist/$name-$new-noarch-1.txz" "$flash/"; cp /sbin/upgradepkg "$work/upgradepkg"
printf '#!/bin/bash\nexit 1\n' > /sbin/upgradepkg
refused upgradepkg "run failed: 'upgradepkg"
cp "$work/upgradepkg" /sbin/upgradepkg; back_at_boot upgradepkg

# And one that reports success without installing: the .plg's own check stops the install
reset; install $old previous4; saved_config; before=$(config_sums)
cp "$work/$new/dist/$name-$new-noarch-1.txz" "$flash/"
printf '#!/bin/bash\nexit 0\n' > /sbin/upgradepkg
refused unrecorded "$name-$new-noarch-1 did not install"
cp "$work/upgradepkg" /sbin/upgradepkg; back_at_boot unrecorded

# The installer itself refuses an Unraid below the .plg's min, and says why
reset; set_version 6.12.15; cp "$work/$new/dist/$name-$new-noarch-1.txz" "$flash/"
plugin install "$work/$new/$name.plg" > "$work/min.log" 2>&1 && fail "min: installed on 6.12.15 though min is $min"
grep -q "installed Unraid version is too low, require at least version $min" "$work/min.log" || { cat "$work/min.log"; fail 'min: no reason given'; }
[ ! -e "$live" ] || fail 'min: files installed below min'

echo "Unraid $version: install, update, boot, the crontab at boot, remove, failed download, two failed upgradepkg cases and min passed"
