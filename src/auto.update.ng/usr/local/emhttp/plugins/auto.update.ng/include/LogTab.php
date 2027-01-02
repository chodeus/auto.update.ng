<?php
namespace AutoUpdateNG;

/** The Log tab: an area's run as it goes, else the log its last run kept, scheduled or for named containers. Every line is escaped where it is shown. */
final class LogTab
{
    /** @return array{running: bool, said: string, lines: list<string>} what the tab shows for $area, 'docker' or 'plugins'; $now: what an update's window shows, the runs for named containers alone */
    public static function read(string $area, bool $now = false): array
    {
        $job = Cron::JOBS[$area];
        if ($now ? Lock::named($job) : Lock::held($job)) {
            $lines = @file(Report::live($area), FILE_IGNORE_NEW_LINES);
            if ($lines === false) return self::answer(true, 'A run is going. ' . Report::live($area) . ' could not be read.');
            return self::answer(true, 'A run is going. Its lines so far:', $lines);
        }
        $records = $now ? [Report::kept($area, true)] : Report::records($area);
        $state = end($records);
        $run = $state->data;
        if (!$run && !$state->unreadable) return self::answer(false, 'No run yet.');
        if (!is_int($run['time'] ?? null)) return self::answer(false, "$state->file could not be read.");
        $when = date(Page::DATE, $run['time']);
        if (!is_array($run['log'] ?? null)) return self::answer(false, "The last run, on $when, kept no log.");
        return self::answer(false, "The last run, on $when:", array_filter($run['log'], 'is_string'));
    }

    private static function answer(bool $running, string $said, array $lines = []): array
    {
        return ['running' => $running, 'said' => $said, 'lines' => array_values($lines)];
    }

    /** The tab's section for $area; log.js asks Log.php for it again, more often while data-running says a run goes */
    public static function html(string $area): string
    {
        $log = self::read($area);
        return '<section class="aung-log" data-area="' . $area . '"' . ($log['running'] ? ' data-running' : '') . '><h3>' . ($area === 'docker' ? 'Docker' : 'Plugins')
            . '</h3><p>' . Page::esc($log['said']) . '</p><pre>' . Page::esc(implode("\n", $log['lines'])) . '</pre></section>';
    }
}
