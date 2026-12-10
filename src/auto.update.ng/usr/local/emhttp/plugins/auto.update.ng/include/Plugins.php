<?php
namespace AutoUpdateNG;

/** The only file that runs Unraid's plugin script or reads the folders it keeps. */
final class Plugins
{
    private const SCRIPT = '/usr/local/emhttp/plugins/dynamix.plugin.manager/scripts/plugin';
    // Unraid's script leaves these two out of its own check: the OS is not a plugin to update
    private const OS = ['unRAIDServer.plg', 'unRAIDServer-.plg'];
    private const OUTPUT = Lock::DIR . '/plugin.out';

    /** Has Unraid download the newest .plg of every installed plugin. False when its script ended with an error. */
    public function check(): bool
    {
        exec(escapeshellarg(self::SCRIPT) . ' checkall 2>&1', $said, $status);
        return $status === 0;
    }

    /** @return array<string, string> each installed plugin's name.plg => the .plg it is installed from, the OS left out */
    public function installed(): array
    {
        $out = [];
        foreach (glob('/var/log/plugins/*.plg') ?: [] as $link) {
            $file = @readlink($link);
            if ($file !== false && !in_array(basename($link), self::OS, true)) $out[basename($link)] = $file;
        }
        return $out;
    }

    /** The .plg Unraid's check downloaded for $name, or null: its check removes the file when the download fails */
    public function checked(string $name): ?string
    {
        $file = "/tmp/plugins/$name";
        return is_file($file) ? $file : null;
    }

    /** One attribute of a .plg as Unraid's script reads it, or null when the file has none */
    public function attribute(string $attribute, string $file): ?string
    {
        exec(escapeshellarg(self::SCRIPT) . ' ' . escapeshellarg($attribute) . ' ' . escapeshellarg($file) . ' 2>/dev/null', $said, $status);
        return $status === 0 ? trim(implode("\n", $said)) : null;
    }

    /** Why Unraid's update would refuse this .plg on this server, or null: its own two tests */
    public function refusal(string $file): ?string
    {
        $min = $this->attribute('min', $file);
        $max = $this->attribute('max', $file) ?: $this->attribute('Unraid', $file);
        if (!$min && !$max) return null;
        $unraid = (string)(@parse_ini_file('/etc/unraid-version')['version'] ?? '');
        if ($unraid === '') return 'has Unraid version limits, and /etc/unraid-version cannot be read';
        if ($min && version_compare($unraid, $min, '<')) return "needs Unraid $min or newer";
        return $max && version_compare($unraid, $max, '>') ? "is for Unraid $max or older" : null;
    }

    /** Why Unraid's check refused the newest .plg of $name, or null. Only 7.4.1 and later say it: before, the check shows the plugin up to date */
    public function invalid(string $name): ?string
    {
        $marker = json_decode((string)@file_get_contents("/tmp/plugins/$name.invalid"), true);
        if (!is_array($marker)) return null;
        $version = $marker['version'] ?? null;
        $summary = $marker['summary'] ?? null;
        return is_string($version) && is_string($summary) ? "Unraid's check refused version $version: $summary" : "Unraid's check refused its newest version";
    }

    /** Unraid's own update of $name to the newest .plg: its hook checks again first. @return string the last line its script said itself: its hooks print too */
    public function update(string $name): string
    {
        // A file, not a pipe: a process the install leaves running would keep a pipe open. A new file each time, as in Hooks
        @unlink(self::OUTPUT);
        exec(escapeshellarg(self::SCRIPT) . ' update ' . escapeshellarg($name) . ' > ' . escapeshellarg(self::OUTPUT) . ' 2>&1 < /dev/null');
        preg_match_all('/^plugin: (.+)$/m', str_replace("\r", "\n", (string)@file_get_contents(self::OUTPUT)), $own);
        return trim((string)end($own[1]));
    }
}
