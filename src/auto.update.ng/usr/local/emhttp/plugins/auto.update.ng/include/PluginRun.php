<?php
namespace AutoUpdateNG;

/** One plugin update run: Unraid's own check, a wait per version, Unraid's own update, judged by the installed version. Language packs too under "all": only a pack's newest version waits. */
final class PluginRun
{
    public const OURS = 'auto.update.ng.plg';
    public const SEEN = State::DIR . '/plugins-seen.json';
    private const DAY = 86400;
    // A daily run starts some seconds off the one before, and one day a year has 23 hours
    private const SLACK = 7200;
    private bool $all;
    private bool $unkept = false;

    /** @param array{mode: string, selected: list<string>, delay: int, notify: bool} $settings */
    public function __construct(private Plugins $plugins, private Report $report, private State $seen, private array $settings)
    {
        $this->all = $settings['mode'] === 'all';
    }

    public function run(): void
    {
        if (!$this->all && !$this->settings['selected']) {
            $this->report->log('No plugin is selected: nothing was checked');
            return;
        }
        $now = time();
        if (!$this->plugins->check($this->all)) {
            $this->report->add('could not check', "Unraid's check for updates", 'it ended with an error, so nothing was updated');
        } elseif (!$this->seen->save($this->records($now))) {
            $this->report->add('needs attention', 'Auto Update NG', "{$this->seen->file} cannot be written, so a plugin update's wait may start again on every run: check the flash drive");
        } elseif ($this->unkept) {
            $this->report->add('needs attention', 'Auto Update NG', Kept::DIR . ' cannot be written, so a version that waits is passed over once a newer one is out: check the flash drive');
        }
        $this->report->end($this->settings['notify']);
    }

    /** Updates what is due. @return array<string, array> name.plg or lang-<name>.xml => the record of its update that still waits */
    private function records(int $now): array
    {
        if ($this->seen->unreadable) $this->report->log("{$this->seen->file} could not be read: every wait for a plugin update starts again");
        $records = $unchecked = [];
        foreach ($this->chosen() as $name => $file) {
            $this->report->title($name, Plugins::shown($file, $name));
            $new = $this->plugins->checked($name);
            // A download that is not a .plg or a pack's .xml has no version
            $to = $new === null ? null : $this->plugins->version($new);
            $why = $to === null ? ["Unraid's check got no usable ." . pathinfo($name, PATHINFO_EXTENSION), ''] : $this->plugins->invalid($name);
            if ($why !== null) {
                $unchecked[$name] = $why;
                $records[$name] = $this->seen->data[$name] ?? null;
                // The check put the installed .plg back and named the version it refused: an older one that has waited still installs
                [$to, $new] = [$to === null ? null : $this->plugins->refused($name), null];
            }
            if ($to === null) continue;
            $from = (string)$this->plugins->version($file);
            // Unraid's own test on its Plugins page
            if (strcmp($to, $from) > 0) $records[$name] = $this->decide($name, $from, $to, $new, $now);
        }
        foreach ($unchecked as $name => [$why, $detail]) $this->report->add('could not check', $name, $why, $detail);
        $records = array_filter($records);
        ksort($records);
        Kept::sweep(array_map(fn($record) => array_column(self::waiting($record), 'version'), $records));
        return $records;
    }

    /** @return list<array{version: string, seen: int}> the versions newer than $installed that wait in one plugin's record, oldest first, each with the run that first saw it */
    public static function waiting(mixed $record, string $installed = ''): array
    {
        $list = is_array($record) && is_array($record['waiting'] ?? null) ? $record['waiting'] : [];
        return array_values(array_filter($list, fn($v) => is_array($v) && is_string($v['version'] ?? null) && is_int($v['seen'] ?? null) && strcmp($v['version'], $installed) > 0));
    }

    /** When a version's wait began: the day its number names, or the run that first saw it when that is earlier or it names no day */
    public static function start(array $v): int
    {
        return min($v['seen'], self::day($v['version']) ?? $v['seen']);
    }

    /** When a version has waited $days: whole days from the day its number names, or days from the run that first saw it, whichever ends first */
    public static function due(array $v, int $days): int
    {
        return min($v['seen'] + $days * self::DAY - self::SLACK, self::day($v['version'], $days) ?? PHP_INT_MAX);
    }

    /** The server's midnight $after days past the day a version number names as year.month.day, as most plugins number a release, or null */
    private static function day(string $version, int $after = 0): ?int
    {
        if (!preg_match('/^(\d{4})\.(\d{1,2})\.(\d{1,2})(?!\d)/', $version, $m) || !checkdate((int)$m[2], (int)$m[3], (int)$m[1])) return null;
        return mktime(0, 0, 0, (int)$m[2], (int)$m[3] + $after, (int)$m[1]);
    }

    /** @return array<string, string> name.plg or lang-<name>.xml => the file it is installed from, for each chosen one Unraid can check */
    private function chosen(): array
    {
        $installed = $this->plugins->installed($this->all);
        if (!$this->all) {
            foreach (array_diff($this->settings['selected'], array_keys($installed)) as $name) $this->report->log("$name: skipped, it is not an installed plugin");
            $installed = array_intersect_key($installed, array_flip($this->settings['selected']));
        }
        $out = [];
        foreach ($installed as $name => $file) {
            if ($this->plugins->checkable($file)) $out[$name] = $file;
            // Under "all" this is every such plugin, every run: say it only for one the user chose
            elseif (!$this->all) $this->report->log("$name: skipped, " . Plugins::NO_ADDRESS);
        }
        // Our own update replaces the files of this run: it goes last
        uksort($out, fn(string $a, string $b) => ($a === self::OURS) <=> ($b === self::OURS));
        return $out;
    }

    /** Updates, waits or warns for one plugin whose newest version, the .plg $new (null when Unraid's check refused it), is newer. @return ?array its record while an update still waits */
    private function decide(string $name, string $from, string $to, ?string $new, int $now): ?array
    {
        $record = $this->record($name, $from, $to, $new, $now);
        // A version Unraid's check refuses keeps its wait, and is not installed while the check refuses it
        $usable = $new === null ? array_filter($record['waiting'], fn($v) => $v['version'] !== $to) : $record['waiting'];
        if (!$usable) return $record['waiting'] ? $record : null;
        $wait = $this->settings['delay'] * self::DAY;
        // Of the versions that have waited, the newest is the one to install. With none, the oldest is the next
        $due = self::newestDue($usable, $this->settings['delay'], $now);
        $record['waiting'] = array_slice($record['waiting'], $due ?? 0);
        $version = $record['waiting'][0]['version'];
        // Unraid's check left only the newest in the place its update takes it from
        $older = $version === $to ? null : Kept::file($name, $version);
        $advice = 'shorten the wait in the Auto Update NG settings, or update it ' . (str_ends_with($name, '.xml') ? 'under Tools > Language' : 'on the Plugins page');
        $fault = null;
        if ($due === null) {
            [$state, $why] = ['waiting', "version $version has waited " . $this->days($now - self::start($record['waiting'][0])) . ' of ' . $this->days($wait)];
        } elseif (($refused = $this->plugins->refusal($older ?? $new)) !== null) {
            [$state, $why, $advice] = ['skipped', "version $version $refused", ''];
        } elseif ($older !== null && ($fault = $this->plugins->fault($older)) !== null) {
            [$state, $why] = ['skipped', "version $version did not pass Unraid's download test"];
        } elseif (!$this->install($name, $from, $version, $older)) {
            return $record;
        } else {
            $rest = array_slice($record['waiting'], 1);
            return $rest ? ['waiting' => $rest, 'since' => $rest[0]['seen'], 'warned' => false] : null;
        }
        $this->report->log("$name: $state: $why" . ($fault === null ? '' : ": $fault"));
        return $this->warned($name, $record, implode(': ', array_filter([$why, $advice])), (string)$fault, $wait, $now);
    }

    /** $record, after one warning once its updates have waited more than twice the wait. $detail goes to the log only */
    private function warned(string $name, array $record, string $why, string $detail, int $wait, int $now): array
    {
        $pending = $now - $record['since'];
        if ($record['warned'] || $pending < self::DAY || $pending <= 2 * $wait) return $record;
        $this->report->add('not updated', $name, 'its updates have waited ' . $this->days($pending) . ": $why", $detail);
        $record['warned'] = true;
        return $record;
    }

    /** @param list<array{version: string, seen: int}> $waiting @return ?int the place of the newest version that has waited $days, or null */
    private static function newestDue(array $waiting, int $days, int $now): ?int
    {
        $due = null;
        foreach ($waiting as $i => $v) {
            if ($now >= self::due($v, $days)) $due = $i;
        }
        return $due;
    }

    /** A plugin's record: each version that waits, from the run that first saw it, and since when its updates wait. Keeps the newest one's .plg, unless Unraid's check refused it */
    private function record(string $name, string $from, string $to, ?string $new, int $now): array
    {
        $old = is_array($this->seen->data[$name] ?? null) ? $this->seen->data[$name] : [];
        $waiting = [];
        foreach (self::waiting($old, $from) as ['version' => $version, 'seen' => $seen]) {
            // Taken back by its author, or no longer the newest with no .plg kept
            if (strcmp($version, $to) > 0 || ($version !== $to && !is_file(Kept::file($name, $version)))) continue;
            // A time ahead of the clock was written while the clock was wrong
            $waiting[] = ['version' => $version, 'seen' => min($seen, $now)];
        }
        // A version Unraid's check refused starts no wait
        if ($new !== null) {
            if (!$waiting || end($waiting)['version'] !== $to) $waiting[] = ['version' => $to, 'seen' => $now];
            // Unraid installs a language pack only from the file its own check downloaded: a newer pack takes the place of one that waits
            if ($this->settings['delay'] > 0 && !str_ends_with($name, '.xml') && !Kept::keep($name, $to, $new)) $this->unkept = true;
        }
        return [
            'waiting' => $waiting,
            // Its updates have waited at least since each waiting version's wait began
            'since' => min(is_int($old['since'] ?? null) ? $old['since'] : $now, $now, ...array_map(self::start(...), $waiting)),
            'warned' => ($old['warned'] ?? false) === true,
        ];
    }

    /** Unraid's own update of one plugin, judged by the version that is installed after it */
    private function install(string $name, string $from, string $to, ?string $older): bool
    {
        $this->report->log("$name: updating from $from to $to");
        $said = $this->plugins->update($name, $older);
        $file = $this->plugins->installed($this->all)[$name] ?? null;
        if ($file !== null && $this->plugins->version($file) === $to) {
            $this->report->add('updated', $name, "from $from to $to");
            return true;
        }
        $said = $said === '' ? '' : "Unraid's installer said: $said";
        if ($file !== null) $this->report->add('not updated', $name, "version $to did not install", $said);
        // Unraid no longer lists it: for a pack, its old version did not install again either
        else $this->report->add('needs attention', $name, "version $to did not install, and Unraid no longer lists it" . (str_ends_with($name, '.xml') ? ': install it again under Tools > Language' : ''), $said);
        return false;
    }

    private function days(int $seconds): string
    {
        $days = intdiv($seconds, self::DAY);
        return $days === 1 ? '1 day' : "$days days";
    }
}
