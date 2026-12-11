<?php
namespace AutoUpdateNG;

/** The frame of a cron entry: one run at a time; a run still going an hour later, or one that stops, is "could not check". */
final class Entry
{
    /** Calls $run(the settings of $group) under the lock of $script; every start but a paused or a second one is left for the settings page. @return int the exit status: 1 when the run stopped */
    public static function run(string $script, Report $report, string $group, string $stuck, callable $run): int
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
                $report->send($notify);
                return 0;
            }
            $report->tee(Report::live($group));
            $settings = Settings::load()[$group];
            $notify = $settings['notify'];
            $run($settings);
        } catch (\Throwable $e) {
            $report->add('could not check', $report->area, 'the run stopped: ' . $e->getMessage() . ($e instanceof \RuntimeException ? '' : " ({$e->getFile()}:{$e->getLine()})"));
            $report->send($notify);
            $status = 1;
        }
        // A second start leaves the last run to the run that is going
        if (!$second) $report->keep(Report::kept($group));
        return $status;
    }
}
