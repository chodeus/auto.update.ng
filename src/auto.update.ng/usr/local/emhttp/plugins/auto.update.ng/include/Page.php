<?php
namespace AutoUpdateNG;

/** What the settings page shows for one area, 'docker' or 'plugins'. Every value that comes from a file is escaped here. */
final class Page
{
    private const SCHEDULES = ['daily' => 'Every day', 'weekly' => 'Every week', 'monthly' => 'Every month', 'custom' => 'Custom (cron)', 'off' => 'Off'];
    private const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
    // Line drawings on a 24 by 24 grid: the sheet gives them their stroke
    private const ICONS = [
        'clock' => '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
        'options' => '<path d="M4 6h8M16 6h4M4 12h2M10 12h10M4 18h10M18 18h2"/><circle cx="14" cy="6" r="2"/><circle cx="8" cy="12" r="2"/><circle cx="16" cy="18" r="2"/>',
        'scripts' => '<path d="M4 17l6-5-6-5M12 19h8"/>',
    ];
    /** This area's saved settings, or its defaults when the settings file cannot be read */
    public readonly array $settings;
    private ?string $unread = null;
    /** Why the one-time import saved nothing on this visit */
    private ?string $uncopied;

    public function __construct(public readonly string $area)
    {
        // Before the first read of the settings: the import makes them
        $this->uncopied = Import::once();
        try {
            $all = Settings::load();
        } catch (\RuntimeException $e) {
            $all = Settings::DEFAULTS;
            $this->unread = $e->getMessage();
        }
        $this->settings = $all[$area];
    }

    public static function esc(string $text): string
    {
        return htmlspecialchars($text, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
    }

    public static function icon(string $name): string
    {
        return '<svg class="aung-icon" viewBox="0 0 24 24" aria-hidden="true">' . self::ICONS[$name] . '</svg>';
    }

    /** The never-both banner */
    public function paused(): string
    {
        if (!Guard::paused()) return '';
        return '<div class="aung-banner"><strong>Auto Update NG is paused.</strong> ' . Guard::OTHER . ' is still installed, and only one of the two may run updates. '
            . 'Remove it on the <a href="/Plugins">Plugins page</a> to switch over. Your settings here are kept.</div>';
    }

    /** The one-time import: why it saved nothing, or that it copied and what it could not copy, until the settings are next saved */
    public function imported(): string
    {
        if ($this->uncopied !== null) return '<div class="aung-banner">' . self::esc($this->uncopied) . '</div>';
        $notes = Import::notes();
        if ($notes === null) return '';
        $out = '<div class="aung-notice">Schedules, choices and scripts were copied once from ' . Guard::OTHER . '. Its own folder was not changed.';
        if ($notes) $out .= '<ul><li>' . implode('</li><li>', array_map(self::esc(...), array_filter($notes, 'is_string'))) . '</li></ul>';
        return "$out</div>";
    }

    /** Why the page shows the defaults, when the settings file cannot be read */
    public function problem(): string
    {
        if ($this->unread === null) return '';
        return '<p class="red-text" role="alert" data-defaults>' . self::esc($this->unread) . '. This page shows the defaults: Apply saves what it shows over that file.</p>';
    }

    /** When the saved schedule starts this area's run. Nothing when the settings file cannot be read: it holds no schedule to tell */
    public function schedule(): string
    {
        if ($this->unread !== null) return '';
        $s = $this->settings;
        $at = sprintf('at %02d:%02d', $s['hour'], $s['minute']);
        $when = match ($s['schedule']) {
            'off' => 'off',
            'daily' => "every day $at",
            'weekly' => 'every ' . self::WEEKDAYS[$s['weekday']] . " $at",
            'monthly' => "day {$s['day']} of every month $at",
            'custom' => 'the cron line ' . self::esc($s['cron']),
        };
        return "<p>Saved schedule: <strong>$when</strong>.</p>";
    }

    /** The <option> elements of the select for $key, the saved value selected */
    public function options(string $key): string
    {
        $choices = match ($key) {
            'schedule' => self::SCHEDULES,
            'weekday' => self::WEEKDAYS,
            'day' => self::numbers(1, Settings::LAST_DAY),
            'hour' => self::numbers(0, 23),
            'minute' => self::numbers(0, 59),
        };
        $out = '';
        foreach ($choices as $value => $text) {
            $out .= "<option value=\"$value\"" . ($value === $this->settings[$key] ? ' selected' : '') . ">$text</option>";
        }
        return $out;
    }

    /** @return array<int, string> each number from $from to $to => its two digits */
    private static function numbers(int $from, int $to): array
    {
        $out = [];
        for ($n = $from; $n <= $to; $n++) $out[$n] = sprintf('%02d', $n);
        return $out;
    }

    /** The saved value of $key, for an input's value attribute */
    public function value(string $key): string
    {
        return self::esc((string)$this->settings[$key]);
    }

    /** This area's last run as its record tells it, or why there is none to show */
    public function lastRun(): string
    {
        $state = Report::kept($this->area);
        $run = $state->data;
        if (!$run && !$state->unreadable) return '<p>Last run: none yet.</p>';
        if (!is_int($run['time'] ?? null) || !is_array($run['counts'] ?? null) || !is_array($run['lines'] ?? null) || !is_string($run['ended'] ?? null)) {
            return '<p class="orange-text">Last run: ' . self::esc($state->file) . ' could not be read.</p>';
        }
        $counts = [];
        foreach (Report::OUTCOMES as $outcome) {
            $count = (int)($run['counts'][$outcome] ?? 0);
            $counts[] = $outcome === 'needs attention' && $count > 0 ? "<span class=\"red-text\">$count $outcome</span>" : "$count $outcome";
        }
        $out = '<p>Last run: ' . date('l j F Y, H:i', $run['time']) . '. ' . implode(', ', $counts) . '.</p><ul>';
        foreach (array_filter($run['lines'], 'is_string') as $line) $out .= '<li>' . self::esc($line) . '</li>';
        return "$out</ul><p>Its log ended with: " . self::esc($run['ended']) . '</p>';
    }

    /** One of the Docker run's own hook scripts: its file, or that there is none */
    public function hook(string $kind): string
    {
        $file = Hooks::DIR . "/$kind";
        return is_file($file) ? '<code>' . self::esc($file) . '</code>' : 'No script';
    }

    /** The time Unraid gives a container to stop, from its Docker settings as DockerClient.php loaded them */
    public static function stopTimeout(array $dockercfg): string
    {
        $seconds = $dockercfg['DOCKER_TIMEOUT'] ?? '';
        if (!is_numeric($seconds)) return 'not set';
        return (int)$seconds === 1 ? '1 second' : (int)$seconds . ' seconds';
    }
}
