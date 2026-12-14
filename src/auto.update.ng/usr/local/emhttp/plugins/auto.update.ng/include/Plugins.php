<?php
namespace AutoUpdateNG;

/** The only file that runs Unraid's plugin and language scripts or reads the folders they keep. A language pack is lang-<name>.xml. */
final class Plugins
{
    private const SCRIPTS = '/usr/local/emhttp/plugins/dynamix.plugin.manager/scripts/';
    // Unraid's script leaves these two out of its own check: the OS is not a plugin to update
    private const OS = ['unRAIDServer.plg', 'unRAIDServer-.plg'];
    private const OUTPUT = Lock::DIR . '/plugin.out';

    /** Has Unraid download the newest file of every installed plugin, and of every pack when asked. False when a script ended with an error. */
    public function check(bool $packs): bool
    {
        foreach ($packs ? ['plugin', 'language'] : ['plugin'] as $script) {
            exec(escapeshellarg(self::SCRIPTS . $script) . ' checkall 2>&1', $said, $status);
            if ($status !== 0) return false;
        }
        return true;
    }

    /** @return array<string, string> each installed plugin's name.plg, and each pack's when asked => the file it is installed from, the OS left out */
    public function installed(bool $packs): array
    {
        $out = [];
        foreach (glob('/var/log/plugins/' . ($packs ? '{*.plg,lang-*.xml}' : '*.plg'), GLOB_BRACE) ?: [] as $link) {
            $file = @readlink($link);
            if ($file !== false && !in_array(basename($link), self::OS, true)) $out[basename($link)] = $file;
        }
        return $out;
    }

    /** Whether Unraid lists $name (name.plg) as installed */
    public static function has(string $name): bool
    {
        return @readlink("/var/log/plugins/$name") !== false;
    }

    /** The file Unraid's check downloaded for $name, or null: both its checks remove the file when the download fails */
    public function checked(string $name): ?string
    {
        $file = "/tmp/plugins/$name";
        return is_file($file) ? $file : null;
    }

    /** @return array{string, string, string} Unraid's script for this file, and its words for the version and for the address it checks */
    private static function words(string $file): array
    {
        return str_ends_with($file, '.xml') ? ['language', 'Version', 'LanguageURL'] : ['plugin', 'version', 'pluginURL'];
    }

    /** One value of a file as Unraid's script reads it, or null when the file has none */
    private function attribute(string $attribute, string $file): ?string
    {
        exec(escapeshellarg(self::SCRIPTS . self::words($file)[0]) . ' ' . escapeshellarg($attribute) . ' ' . escapeshellarg($file) . ' 2>/dev/null', $said, $status);
        return $status === 0 ? trim(implode("\n", $said)) : null;
    }

    public function version(string $file): ?string
    {
        return $this->attribute(self::words($file)[1], $file);
    }

    /** Why a plugin checkable() says no to is not updated: the run's log and the settings page say it */
    public const NO_ADDRESS = 'its .plg names no address to check for updates';

    /** Whether Unraid's check asks anyone about it */
    public function checkable(string $file): bool
    {
        return (bool)$this->attribute(self::words($file)[2], $file);
    }

    /** Why Unraid's update would refuse this .plg on this server, or null: its own two tests. A pack has no such limits */
    public function refusal(string $file): ?string
    {
        if (str_ends_with($file, '.xml')) return null;
        $min = $this->attribute('min', $file);
        $max = $this->attribute('max', $file) ?: $this->attribute('Unraid', $file);
        if (!$min && !$max) return null;
        $unraid = (string)(@parse_ini_file('/etc/unraid-version')['version'] ?? '');
        if ($unraid === '') return 'has Unraid version limits, and /etc/unraid-version cannot be read';
        if ($min && version_compare($unraid, $min, '<')) return "needs Unraid $min or newer";
        return $max && version_compare($unraid, $max, '>') ? "is for Unraid $max or older" : null;
    }

    /** What Unraid's check wrote when it refused the newest .plg of $name, or null. Unraid writes it from 7.4.0: before, the check shows the plugin up to date */
    private static function marker(string $name): ?array
    {
        $marker = json_decode((string)@file_get_contents("/tmp/plugins/$name.invalid"), true);
        return is_array($marker) ? $marker : null;
    }

    /** @return ?array{string, string} why Unraid's check refused the newest .plg of $name and its own words, or null */
    public function invalid(string $name): ?array
    {
        $marker = self::marker($name);
        if ($marker === null) return null;
        $version = $marker['version'] ?? null;
        $summary = $marker['summary'] ?? null;
        return is_string($version) && is_string($summary) ? ["Unraid's check refused version $version", $summary] : ["Unraid's check refused its newest version", ''];
    }

    /** The version Unraid's check refused for $name, or null. The check puts the installed .plg back in the place of the refused one */
    public function refused(string $name): ?string
    {
        $version = self::marker($name)['version'] ?? null;
        return is_string($version) ? $version : null;
    }

    /** What Unraid's own test said against a .plg's downloads, or null: each file it names with a hash still downloads and matches */
    public function fault(string $file): ?string
    {
        exec(escapeshellarg(self::SCRIPTS . 'plugin') . ' validate ' . escapeshellarg($file) . ' 2>&1', $said, $status);
        return $status === 0 ? null : (preg_replace('/^plugin: /', '', trim((string)end($said))) ?: 'it failed');
    }

    /** Unraid's own update of $name to its newest file, or to $older, a plugin's .plg of ours. @return string the last line its script said itself: its hooks print too */
    public function update(string $name, ?string $older = null): string
    {
        $script = escapeshellarg(self::SCRIPTS . self::words($name)[0]);
        $pack = str_ends_with($name, '.xml');
        // Unraid's update only installs the newest: its hook checks again first. Its install takes a newer file as an update
        $command = $older === null ? 'update ' . escapeshellarg($pack ? substr($name, 5, -4) : $name) : 'install ' . escapeshellarg($older);
        // A file, not a pipe: a process the install leaves running would keep a pipe open. A new file each time, as in Hooks
        @unlink(self::OUTPUT);
        exec("$script $command > " . escapeshellarg(self::OUTPUT) . ' 2>&1 < /dev/null');
        clearstatcache(true, "/var/log/plugins/$name");
        // Unraid unlists a pack before it installs the new one. After a failure its boot command lists the old one again
        if ($pack && !is_link("/var/log/plugins/$name")) exec("$script install " . escapeshellarg("/boot/config/plugins/$name") . ' > /dev/null 2>&1 < /dev/null');
        preg_match_all('/^' . self::words($name)[0] . ': (.+)$/m', str_replace("\r", "\n", (string)@file_get_contents(self::OUTPUT)), $own);
        return trim((string)end($own[1]));
    }
}
