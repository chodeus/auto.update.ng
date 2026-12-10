<?php
namespace AutoUpdateNG;

/** One plugin update run: Unraid's own check, a wait per new version, Unraid's own update, judged by the installed version. Language packs too under "all". */
final class PluginRun
{
    private const OURS = 'auto.update.ng.plg';
    private const DAY = 86400;
    // A daily run starts some seconds off the one before, and one day a year has 23 hours
    private const SLACK = 7200;
    private bool $all;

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
        }
        $this->report->send($this->settings['notify']);
    }

    /** Updates what is due. @return array<string, array> name.plg or lang-<name>.xml => the record of its update that still waits */
    private function records(int $now): array
    {
        if ($this->seen->unreadable) $this->report->log("{$this->seen->file} could not be read: every wait for a plugin update starts again");
        $records = $unchecked = [];
        foreach ($this->chosen() as $name => $file) {
            $new = $this->plugins->checked($name);
            // A download that is not a .plg or a pack's .xml has no version
            $to = $new === null ? null : $this->plugins->version($new);
            $why = $to === null ? "Unraid's check got no usable ." . pathinfo($name, PATHINFO_EXTENSION) : $this->plugins->invalid($name);
            if ($why !== null) {
                $unchecked[$name] = $why;
                $records[$name] = $this->seen->data[$name] ?? null;
                continue;
            }
            $from = (string)$this->plugins->version($file);
            // Unraid's own test on its Plugins page
            if (strcmp($to, $from) > 0) $records[$name] = $this->decide($name, $from, $to, $this->plugins->refusal($new), $now);
        }
        foreach ($unchecked as $name => $why) $this->report->add('could not check', $name, $why);
        $records = array_filter($records);
        ksort($records);
        return $records;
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
            elseif (!$this->all) $this->report->log("$name: skipped, its .plg names no address to check for updates");
        }
        // Our own update replaces the files of this run: it goes last
        uksort($out, fn(string $a, string $b) => ($a === self::OURS) <=> ($b === self::OURS));
        return $out;
    }

    /** Updates, waits or warns for one plugin with a newer version. @return ?array its record while an update still waits */
    private function decide(string $name, string $from, string $to, ?string $refused, int $now): ?array
    {
        $record = $this->record($name, $to, $now);
        $wait = $this->settings['delay'] * self::DAY;
        if ($refused !== null) {
            $this->report->log("$name: skipped: version $to $refused");
        } elseif ($now - $record['seen'] < $wait - self::SLACK) {
            $this->report->log("$name: waiting: version $to has waited " . $this->days($now - $record['seen']) . ' of ' . $this->days($wait));
        } else {
            return $this->install($name, $from, $to) ? null : $record;
        }
        $pending = $now - $record['since'];
        if ($record['warned'] || $pending < self::DAY || $pending <= 2 * $wait) return $record;
        $why = $refused !== null ? "version $to $refused"
            : "$to is the newest, and its own wait of " . $this->days($wait) . ' is not over. Shorten the wait in the Auto Update NG settings, or update it on the Plugins page';
        $this->report->add('not updated', $name, 'its updates have waited ' . $this->days($pending) . ": $why");
        $record['warned'] = true;
        return $record;
    }

    /** A plugin's waiting update: the wait starts again with each newer version, the count of waiting days only once the plugin is up to date */
    private function record(string $name, string $version, int $now): array
    {
        $old = is_array($this->seen->data[$name] ?? null) ? $this->seen->data[$name] : [];
        $same = ($old['version'] ?? null) === $version && is_int($old['seen'] ?? null);
        return [
            'version' => $version,
            // A time ahead of the clock was written while the clock was wrong
            'seen' => $same ? min($old['seen'], $now) : $now,
            'since' => is_int($old['since'] ?? null) ? min($old['since'], $now) : $now,
            'warned' => ($old['warned'] ?? false) === true,
        ];
    }

    /** Unraid's own update of one plugin, judged by the version that is installed after it */
    private function install(string $name, string $from, string $to): bool
    {
        $this->report->log("$name: updating from $from to $to");
        $said = $this->plugins->update($name);
        $file = $this->plugins->installed($this->all)[$name] ?? null;
        if ($file !== null && $this->plugins->version($file) === $to) {
            $this->report->add('updated', $name, "from $from to $to");
            return true;
        }
        $why = "version $to did not install" . ($said === '' ? '' : ": Unraid's installer said: $said");
        if ($file !== null) $this->report->add('not updated', $name, $why);
        // Unraid no longer lists it: for a pack, its old version did not install again either
        else $this->report->add('needs attention', $name, "$why, and Unraid no longer lists it" . (str_ends_with($name, '.xml') ? ': install it again under Tools > Language' : ''));
        return false;
    }

    private function days(int $seconds): string
    {
        $days = intdiv($seconds, self::DAY);
        return $days === 1 ? '1 day' : "$days days";
    }
}
