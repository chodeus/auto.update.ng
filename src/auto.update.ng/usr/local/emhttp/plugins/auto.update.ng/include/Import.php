<?php
namespace AutoUpdateNG;

/** The one-time copy of ca.update.applications' settings and scripts, while this plugin has no settings yet. The other plugin's folder is only read. */
final class Import
{
    private const FROM = '/boot/config/plugins/' . Guard::OTHER;
    private const RECORD = State::DIR . '/imported.json';
    // The other plugin's folder for each kind of hook, and its file there for the whole run
    private const SCRIPTS = ['stopping' => ['before', 'stop_all'], 'starting' => ['after', 'start_all']];

    /** Read-only: whether the explicit import action has settings or scripts to copy */
    public static function available(): bool
    {
        return !file_exists(Settings::FILE) && is_dir(self::FROM)
            && (file_exists(self::FROM . '/DockerUpdateSettings.json') || file_exists(self::FROM . '/AutoUpdateSettings.json') || self::scripts());
    }

    /** Copies what the other plugin left on the flash after an explicit POST. Null, or why nothing was saved: the user can try again */
    public static function once(): ?string
    {
        if (file_exists(Settings::FILE) || !is_dir(self::FROM)) return null;
        $notes = [];
        $new = Settings::DEFAULTS;
        $docker = self::read('DockerUpdateSettings.json', $notes);
        if ($docker !== null) {
            $global = self::group($docker, 'global');
            $chosen = array_filter(self::group($docker, 'containers'), fn($container) => self::yes($container['update'] ?? null));
            $new['docker'] = self::schedule(self::group($docker, 'cron'), 'dockerCron', 'Docker', $notes) + [
                'mode' => self::yes($global['dockerUpdateAll'] ?? null) ? 'all' : 'selected',
                'selected' => array_map('strval', array_keys($chosen)),
                'notify' => self::yes($global['dockerNotify'] ?? null) ?? true,
            ] + $new['docker'];
        }
        $plugins = self::read('AutoUpdateSettings.json', $notes);
        if ($plugins !== null) {
            $chosen = array_filter($plugins, fn($value, $key) => str_ends_with((string)$key, '.plg') && $key !== Guard::OTHER . '.plg' && self::yes($value), ARRAY_FILTER_USE_BOTH);
            $delay = self::number($plugins['delay'] ?? $new['plugins']['delay']);
            if (!Settings::valid('delay', $delay)) $delay = null;
            if ($delay === null) $notes[] = "The wait before a plugin update could not be copied: it is {$new['plugins']['delay']} days.";
            $new['plugins'] = self::schedule(self::group($plugins, 'cron'), 'pluginCron', 'plugin', $notes) + [
                'mode' => self::yes($plugins['Global'] ?? null) ? 'all' : 'selected',
                'selected' => array_map('strval', array_keys($chosen)),
                'notify' => self::yes($plugins['notify'] ?? null) ?? true,
                'delay' => $delay ?? $new['plugins']['delay'],
            ] + $new['plugins'];
        }
        $scripts = self::scripts();
        // The folder holds nothing of these: no settings are made, and the page has nothing to tell
        if ($docker === null && $plugins === null && !$scripts && !$notes) return null;
        try {
            $saved = Settings::save($new);
        } catch (\RuntimeException $e) {
            return 'The settings of ' . Guard::OTHER . ' could not be copied: ' . $e->getMessage() . '. Use Import settings to try again.';
        }
        self::copy($scripts, $notes);
        $problem = Cron::apply($saved);
        if ($problem !== null) $notes[] = "The copied schedules are saved but could not be set: $problem. Save a change on this page to set them.";
        (new State(self::RECORD))->save(['notes' => $notes]);
        return null;
    }

    /** What the copy could not take over, for the page's notice; null when there is no copy to tell of */
    public static function notes(): ?array
    {
        $notes = (new State(self::RECORD))->data['notes'] ?? null;
        return is_array($notes) ? $notes : null;
    }

    /** The notice ends: the user dismissed it or saved. False when its record is still there */
    public static function forget(): bool
    {
        return @unlink(self::RECORD) || !file_exists(self::RECORD);
    }

    /** One of the other plugin's two files. Null when it is not there, or cannot be read, which is noted */
    private static function read(string $name, array &$notes): ?array
    {
        $file = self::FROM . "/$name";
        if (!file_exists($file)) return null;
        $data = json_decode((string)@file_get_contents($file), true);
        if (!is_array($data)) $notes[] = "$file could not be read: its settings were not copied.";
        return is_array($data) ? $data : null;
    }

    private static function group(array $data, string $key): array
    {
        return is_array($data[$key] ?? null) ? $data[$key] : [];
    }

    /** The schedule settings for one of the other plugin's cron groups. None when it is off, or holds a value this plugin does not take, which is noted */
    private static function schedule(array $old, string $prefix, string $whose, array &$notes): array
    {
        $value = fn(string $key) => $old[$prefix . $key] ?? null;
        $kind = $value('Frequency') ?? 'disabled';
        if (is_string($kind)) $kind = strtolower($kind);
        if ($kind === 'disabled') return [];
        $new = ['schedule' => $kind, 'hour' => self::number($value('Hour')), 'minute' => self::number($value('Minute'))];
        if ($kind === 'weekly') $new['weekday'] = self::number($value('Day'));
        if ($kind === 'monthly') $new['day'] = self::number($value('DayOfMonth'));
        // A day that not every month has keeps what it did, as a cron line
        if ($kind === 'monthly' && $new['day'] > Settings::LAST_DAY) $new = ['schedule' => 'custom', 'cron' => "{$new['minute']} {$new['hour']} {$new['day']} * *"];
        if ($kind === 'custom') $new = ['schedule' => 'custom', 'cron' => is_string($value('Custom')) ? trim((string)preg_replace('/\s+/', ' ', $value('Custom'))) : ''];
        foreach ($new as $key => $part) {
            if ($part !== '' && Settings::valid($key, $part)) continue;
            $notes[] = "The $whose schedule could not be copied: set it on this page.";
            return [];
        }
        return $new;
    }

    /** @return array<string, string> each of the other plugin's scripts => the hook it becomes. A hook that is there already is kept */
    private static function scripts(): array
    {
        $out = [];
        foreach (self::SCRIPTS as $folder => [$kind, $whole]) {
            foreach (glob(self::FROM . "/scripts/$folder/*") ?: [] as $file) {
                $to = Hooks::DIR . (basename($file) === $whole ? "/$kind-all" : "/$kind/" . basename($file));
                if (is_file($file) && !file_exists($to)) $out[$file] = $to;
            }
        }
        return $out;
    }

    /** Copies each script to its hook; a failed copy is noted */
    private static function copy(array $scripts, array &$notes): void
    {
        foreach ($scripts as $file => $to) {
            if ((is_dir(dirname($to)) || @mkdir(dirname($to), 0755, true)) && @copy($file, $to)) continue;
            $notes[] = "The script $file could not be copied.";
        }
    }

    /** The other plugin's ways to write yes and no; null for anything else */
    private static function yes(mixed $value): ?bool
    {
        if (in_array($value, [true, 'true', 'yes'], true)) return true;
        return in_array($value, [false, 'false', 'no'], true) ? false : null;
    }

    /** A whole number of 0 or more, written as a number or as text; null for anything else */
    private static function number(mixed $value): ?int
    {
        if (is_string($value) && ctype_digit($value)) return (int)$value;
        return is_int($value) && $value >= 0 ? $value : null;
    }
}
