<?php
namespace AutoUpdateNG;

/** The plugin's settings file. No file means the defaults; a file that cannot be read, or holds a wrong value, throws. */
final class Settings
{
    public const FILE = '/boot/config/plugins/auto.update.ng/settings.json';
    // A fresh install updates nothing: nothing is selected
    public const DEFAULTS = [
        'docker' => ['mode' => 'selected', 'selected' => [], 'notify' => true],
        'plugins' => ['mode' => 'selected', 'selected' => [], 'delay' => 3, 'notify' => true],
    ];

    /** @throws \RuntimeException with a line for the log */
    public static function load(string $file = self::FILE): array
    {
        if (!file_exists($file)) return self::DEFAULTS;
        $raw = @file_get_contents($file);
        $data = $raw === false ? null : json_decode($raw, true);
        if (!is_array($data)) throw new \RuntimeException("$file cannot be read as settings");
        $out = self::DEFAULTS;
        foreach (self::DEFAULTS as $area => $defaults) {
            $given = array_key_exists($area, $data) ? $data[$area] : [];
            if (!is_array($given) || ($given !== [] && array_is_list($given))) throw new \RuntimeException("$file: $area is not a group of settings");
            foreach (array_intersect_key($given, $defaults) as $key => $value) {
                if (!self::valid($key, $value)) throw new \RuntimeException("$file: $area.$key has a value that is not allowed");
                $out[$area][$key] = $value;
            }
        }
        return $out;
    }

    private static function valid(string $key, mixed $value): bool
    {
        return match ($key) {
            'mode' => $value === 'all' || $value === 'selected',
            'selected' => is_array($value) && array_is_list($value) && $value === array_filter($value, 'is_string'),
            'notify' => is_bool($value),
            'delay' => is_int($value) && $value >= 0 && $value <= 365,
        };
    }
}
