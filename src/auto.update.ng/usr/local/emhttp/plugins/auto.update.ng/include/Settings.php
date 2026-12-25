<?php
namespace AutoUpdateNG;

/** The plugin's settings file. No file means the defaults; a file that cannot be read, or holds a wrong value, throws. */
final class Settings
{
    public const FILE = '/boot/config/plugins/auto.update.ng/settings.json';
    /** What a policy does with a new version, and its words on the page */
    public const ACTIONS = ['auto' => 'Update automatically', 'notify' => 'Only notify', 'never' => 'Never update'];
    // The two policies a fresh install has. All and Selected are these two: see Policies
    private const AUTOMATIC = ['id' => 'auto', 'name' => 'Automatic', 'action' => 'auto', 'days' => 0];
    private const OFF = ['id' => 'off', 'name' => 'Off', 'action' => 'never', 'days' => 0];
    // The longest name of a policy, in characters
    public const MAX_NAME = 40;
    // A fresh install updates nothing: no schedule is on, and no container or plugin is selected
    public const DEFAULTS = [
        'docker' => ['schedule' => 'off', 'hour' => 1, 'minute' => 0, 'weekday' => 0, 'day' => 1, 'cron' => '',
            'mode' => 'selected', 'selected' => [], 'policies' => [self::AUTOMATIC, self::OFF], 'default' => 'off', 'assigned' => [], 'notify' => true],
        'plugins' => ['schedule' => 'off', 'hour' => 0, 'minute' => 30, 'weekday' => 0, 'day' => 1, 'cron' => '',
            'mode' => 'selected', 'selected' => [], 'delay' => 3, 'notify' => true],
    ];
    // The lowest and highest number in each field of a cron line: minute, hour, day, month, weekday (0 is Sunday)
    private const CRON = [[0, 59], [0, 23], [1, 31], [1, 12], [0, 6]];
    // The last day of the month a schedule takes: every month has it
    public const LAST_DAY = 28;
    // The longest wait in days: a bigger one overflowed
    public const MAX_DELAY = 365;

    /** @throws \RuntimeException with a line for the log */
    public static function load(string $file = self::FILE): array
    {
        if (!file_exists($file)) return self::DEFAULTS;
        $raw = @file_get_contents($file);
        $data = $raw === false ? null : json_decode($raw, true);
        if (!is_array($data)) throw new \RuntimeException("$file cannot be read as settings");
        $out = [];
        foreach (self::DEFAULTS as $area => $defaults) {
            $given = array_key_exists($area, $data) ? $data[$area] : [];
            if (!is_array($given) || ($given !== [] && array_is_list($given))) throw new \RuntimeException("$file: $area is not a group of settings");
            $out[$area] = array_replace($defaults, array_intersect_key($given, $defaults));
            $problem = self::problem($area, $out[$area]);
            if ($problem !== null) throw new \RuntimeException("$file: $problem");
        }
        return $out;
    }

    /** Saves $data when it holds every setting and nothing else, each allowed, and returns it as read back. @throws \RuntimeException with a line for the user */
    public static function save(mixed $data, string $file = self::FILE): array
    {
        if (!is_array($data) || array_diff_key($data, self::DEFAULTS)) throw new \RuntimeException('what was sent is not a set of settings');
        $clean = [];
        foreach (self::DEFAULTS as $area => $defaults) {
            $given = $data[$area] ?? null;
            if (!is_array($given) || array_diff_key($defaults, $given) || array_diff_key($given, $defaults)) {
                throw new \RuntimeException("$area does not hold each of its settings and nothing else");
            }
            $clean[$area] = array_replace($defaults, $given);
            $problem = self::problem($area, $clean[$area]);
            if ($problem !== null) throw new \RuntimeException($problem);
        }
        if (!(new State($file))->save($clean)) throw new \RuntimeException("$file could not be written");
        if (self::load($file) !== $clean) throw new \RuntimeException("$file does not hold what was saved");
        return $clean;
    }

    /** What is wrong with the first setting of $area that is not allowed; null when each is */
    private static function problem(string $area, array $values): ?string
    {
        foreach ($values as $key => $value) {
            // Only containers have policies
            if (!self::valid($key, $value) || ($key === 'mode' && $value === 'policies' && $area !== 'docker')) return "$area.$key has a value that is not allowed";
        }
        if ($values['schedule'] === 'custom' && $values['cron'] === '') return "$area: a custom schedule needs a cron line";
        // A container's policy that is not in the list is no reason to stop every update: Policies::of() knows none, and the run leaves that container alone
        return $area !== 'docker' || in_array($values['default'], array_column($values['policies'], 'id'), true) ? null : 'docker: the default policy is not in the list';
    }

    /** Whether $value is allowed for the setting $key */
    public static function valid(string $key, mixed $value): bool
    {
        return match ($key) {
            'schedule' => in_array($value, ['off', 'daily', 'weekly', 'monthly', 'custom'], true),
            'hour' => in_array($value, range(0, 23), true),
            'minute' => in_array($value, range(0, 59), true),
            'weekday' => in_array($value, range(0, 6), true),
            'day' => in_array($value, range(1, self::LAST_DAY), true),
            'cron' => $value === '' || (is_string($value) && self::cron($value)),
            'mode' => in_array($value, ['all', 'selected', 'policies'], true),
            'selected' => is_array($value) && array_is_list($value) && $value === array_filter($value, 'is_string'),
            'notify' => is_bool($value),
            'delay' => is_int($value) && $value >= 0 && $value <= self::MAX_DELAY,
            'policies' => self::policies($value),
            'default' => is_string($value) && $value !== '',
            'assigned' => is_array($value) && $value === array_filter($value, fn($id) => is_string($id) && $id !== ''),
        };
    }

    /** One policy or more, each with its own id and its own name */
    private static function policies(mixed $list): bool
    {
        if (!is_array($list) || !$list || !array_is_list($list)) return false;
        foreach ($list as $p) {
            if (!is_array($p) || count($p) !== count(self::OFF) || array_diff_key(self::OFF, $p) || !is_string($p['id']) || !preg_match('/^[a-z0-9]{1,32}$/D', $p['id'])) return false;
            if (!is_string($p['name']) || !preg_match('/^\S(?:.{0,' . (self::MAX_NAME - 2) . '}\S)?$/Du', $p['name'])) return false;
            if (!is_string($p['action']) || !isset(self::ACTIONS[$p['action']]) || !self::valid('delay', $p['days'])) return false;
        }
        $distinct = fn(array $values) => count(array_unique($values, SORT_STRING)) === count($values);
        return $distinct(array_column($list, 'id')) && $distinct(array_map(fn(array $p) => mb_strtolower($p['name'], 'UTF-8'), $list));
    }

    /** A custom cron line the plugin takes: five fields with one space between them, made of numbers and * , - / */
    private static function cron(string $line): bool
    {
        $fields = explode(' ', $line);
        if (count($fields) !== 5) return false;
        foreach ($fields as $i => $field) {
            foreach (explode(',', $field) as $part) {
                if (!self::part($part, ...self::CRON[$i])) return false;
            }
        }
        return true;
    }

    /** One item of a cron field: *, a number or a range, within $min to $max. Only * and a range take a step */
    private static function part(string $part, int $min, int $max): bool
    {
        // D: a line end is no part of a number
        if (!preg_match('/^(?:\*|(\d{1,2})(?:-(\d{1,2}))?)(?:\/(\d{1,2}))?$/D', $part, $m, PREG_UNMATCHED_AS_NULL)) return false;
        [, $from, $to, $step] = $m;
        if ($step !== null && ((int)$step < 1 || ($from !== null && $to === null))) return false;
        return $from === null || ((int)$from >= $min && (int)$from <= (int)($to ?? $from) && (int)($to ?? $from) <= $max);
    }
}
