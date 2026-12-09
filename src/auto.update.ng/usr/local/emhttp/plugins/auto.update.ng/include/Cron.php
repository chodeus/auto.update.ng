<?php
namespace AutoUpdateNG;

/** The plugin's cron files on the flash, one for each schedule that is on. Unraid's update_cron loads them into the system crontab. */
final class Cron
{
    private const JOBS = ['docker' => 'update_containers', 'plugins' => 'update_plugins'];

    /** Makes the cron files and the system crontab follow $settings. Null, or what did not work as a line for the user */
    public static function apply(array $settings, string $dir = State::DIR): ?string
    {
        $problems = [];
        foreach (self::JOBS as $area => $script) {
            $fields = self::fields($settings[$area]);
            $text = $fields === null ? null : "# Auto Update NG, from its settings\n$fields " . dirname(__DIR__) . "/scripts/$script > /dev/null 2>&1\n";
            if (!self::write("$dir/$area.cron", $text)) $problems[] = "$dir/$area.cron could not be " . ($text === null ? 'removed' : 'written');
        }
        // After a failed write too: the other file may have changed
        exec('/usr/local/sbin/update_cron 2>&1', $said, $status);
        if ($status !== 0) $problems[] = "Unraid's update_cron ended with an error: " . implode(' ', $said);
        return $problems ? implode('; ', $problems) : null;
    }

    /** The five cron fields of one area's schedule; null when it is off */
    private static function fields(array $area): ?string
    {
        return match ($area['schedule']) {
            'daily' => "{$area['minute']} {$area['hour']} * * *",
            'weekly' => "{$area['minute']} {$area['hour']} * * {$area['weekday']}",
            'monthly' => "{$area['minute']} {$area['hour']} {$area['day']} * *",
            'custom' => $area['cron'],
            'off' => null,
        };
    }

    /** False when $file could not be made to hold $text, or could not be removed for null. An unchanged file is not written */
    private static function write(string $file, ?string $text): bool
    {
        if ($text === null) return !file_exists($file) || @unlink($file);
        if (@file_get_contents($file) === $text) return true;
        return @file_put_contents("$file.tmp", $text) !== false && @rename("$file.tmp", $file);
    }
}
