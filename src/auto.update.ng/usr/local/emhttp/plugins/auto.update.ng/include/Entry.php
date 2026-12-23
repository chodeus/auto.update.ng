<?php
namespace AutoUpdateNG;

/** The frame of a cron entry, and of a run the page starts: one run at a time; a run still going an hour later, or one that stops, is "could not check". */
final class Entry
{
    /** Calls $run(the settings of $group) under the lock of $script; every start but a paused or a second one is left for the settings page; $now: the page started this run, and it keeps a record of its own. @return int the exit status: 1 when the run stopped */
    public static function run(string $script, Report $report, string $group, string $stuck, callable $run, bool $now = false): int
    {
        $notify = Settings::DEFAULTS[$group]['notify'];
        $status = 0;
        $second = false;
        try {
            // Never both: a paused run takes no lock and sends nothing
            if (Guard::paused()) {
                $report->log("$report->area: " . Guard::LINE);
                return 0;
            }
            if (!Lock::take($script)) {
                $second = true;
                $age = Lock::age($script);
                // dcron can start a job twice in one minute: only a run still going an hour later is reported
                if ($age === null || $age < 3600) {
                    $report->log("$report->area: another run is still going: this one ends");
                    return 0;
                }
                $notify = Settings::load()[$group]['notify'];
                $report->add('could not check', $report->area, 'an earlier run started ' . intdiv($age, 60) . " minutes ago and is still going: $stuck");
                $report->end($notify);
                $report->notify();
                return 0;
            }
            $report->tee(Report::live($group));
            $settings = Settings::load()[$group];
            $notify = $settings['notify'];
            $run($settings);
        } catch (\Throwable $e) {
            // A RuntimeException's message is the plugin's own words; any other error's goes to the log only
            $own = $e instanceof \RuntimeException;
            $report->add('could not check', $report->area, 'the run stopped' . ($own ? ': ' . $e->getMessage() : ''), $own ? '' : "{$e->getMessage()} ({$e->getFile()}:{$e->getLine()})");
            $report->end($notify);
            $status = 1;
        }
        // A second start leaves the last run to the run that is going
        $kept = Report::kept($group, $now);
        if (!$second && !$report->keep($kept, $now ? Report::results($group) : [])) $report->add('needs attention', 'Auto Update NG', "$kept->file could not be written, so the settings page does not show this run: check the flash drive");
        $report->notify();
        return $status;
    }
}
