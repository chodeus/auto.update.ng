<?php
namespace AutoUpdateNG;

/** What the settings page shows for one area, 'docker' or 'plugins'. Every value that comes from a file is escaped here. */
final class Page
{
    private const SCHEDULES = ['daily' => 'Every day', 'weekly' => 'Every week', 'monthly' => 'Every month', 'custom' => 'Custom (cron)', 'off' => 'Off'];
    private const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
    /** How a run's time is shown, as date() takes it */
    public const DATE = 'l j F Y, H:i';
    // Line drawings on a 24 by 24 grid: the sheet gives them their stroke
    private const ICONS = [
        'clock' => '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
        'options' => '<path d="M4 6h8M16 6h4M4 12h2M10 12h10M4 18h10M18 18h2"/><circle cx="14" cy="6" r="2"/><circle cx="8" cy="12" r="2"/><circle cx="16" cy="18" r="2"/>',
        'scripts' => '<path d="M4 17l6-5-6-5M12 19h8"/>',
        'box' => '<path d="M21 8l-9-5-9 5v8l9 5 9-5V8z"/><path d="M3 8l9 5 9-5M12 13v8"/>',
        'plug' => '<path d="M9 2v6M15 2v6M6 8h12v4a6 6 0 0 1-12 0V8zM12 18v4"/>',
        'search' => '<circle cx="11" cy="11" r="7"/><path d="M21 21l-4.3-4.3"/>',
    ];
    /** This area's saved settings, or its defaults when the settings file cannot be read */
    public readonly array $settings;
    private ?string $unread = null;

    public function __construct(public readonly string $area)
    {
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
        // Removing the other plugin may delete what it saved: an import still on offer comes first
        $next = Import::available()
            ? 'Choose Import settings below first, then remove it on the <a href="/Plugins">Plugins page</a> to switch over.'
            : 'Remove it on the <a href="/Plugins">Plugins page</a> to switch over. Your settings here are kept.';
        return '<div class="aung-banner"><strong>Auto Update NG is paused.</strong> ' . Guard::OTHER . " is still installed, and only one of the two may run updates. $next</div>";
    }

    /** Offer an explicit import, or show what the completed import copied until it is dismissed or settings are saved */
    public function imported(): string
    {
        if (Import::available()) {
            // A save makes the settings file, and Import::available() is false from then on
            return '<div class="aung-notice"><div>Import settings copies the schedules, choices and scripts that ' . Guard::OTHER . ' saved. '
                . 'Its folder is not changed. Applying a change here first ends this offer.</div>'
                . '<p class="aung-import"><button type="button">Import settings</button> <span role="status"></span></p></div>';
        }
        $notes = Import::notes();
        if ($notes === null) return '';
        $out = '<div class="aung-notice"><div>Schedules, choices and scripts were copied once from ' . Guard::OTHER . '. Its own folder was not changed.';
        if ($notes) $out .= '<ul><li>' . implode('</li><li>', array_map(self::esc(...), array_filter($notes, 'is_string'))) . '</li></ul>';
        // settings.js posts the button to Dismiss.php
        return "$out</div><p class=\"aung-dismiss\"><button type=\"button\">Dismiss</button> <span role=\"status\"></span></p></div>";
    }

    /** Why the page shows the defaults, when the settings file cannot be read */
    public function problem(): string
    {
        if ($this->unread === null) return '';
        return '<p class="red-text" role="alert" data-defaults>' . self::esc($this->unread) . '. This page shows the defaults: Apply saves what it shows over that file.</p>';
    }

    /** The panel above the settings: what the saved settings update and when, beside the last run's tiles */
    public function summary(Choices $list): string
    {
        [$lead, $more] = $this->headline($list);
        [$when, $body] = $this->lastRun($list);
        return '<section class="aung-summary" aria-label="' . ($this->area === 'docker' ? 'Docker' : 'Plugin') . ' update summary">'
            // The last run's time heads the panel, over the headline; its tiles go beside them when the width allows (the sheet)
            // A space between the parts: text read out of the page (a screen reader, a copy) keeps its words apart
            . "<div class=\"aung-lead\"><div class=\"aung-last\"><span>{$this->ran()}</span> $when</div> " . $lead . ($more === '' ? '' : " <p class=\"aung-more\">$more</p>") . '</div>'
            . " <div class=\"aung-run\">$body</div></section>";
    }

    /** @return array{string, string} what the saved settings update and when, and the line under it; both '' when the settings file cannot be read */
    private function headline(Choices $list): array
    {
        if ($this->unread !== null) return ['', ''];
        $s = $this->settings;
        $paused = Guard::paused() ? ' <span class="aung-paused">Paused</span>' : '';
        [$things, $one, $whose, $more] = $this->area === 'docker'
            ? ['containers', 'container', 'Docker', 'One container at a time. A stopped container stays stopped.']
            : ['plugins', 'plugin', 'Plugin', 'Auto Update NG goes last when it is updated.'];
        if ($s['schedule'] === 'off') {
            return ["<h2>$whose updates are <strong>off</strong>.$paused</h2>", "Pick a schedule below to turn them on. Your $one choices are kept."];
        }
        $at = sprintf('at %02d:%02d', $s['hour'], $s['minute']);
        $when = match ($s['schedule']) {
            'daily' => "every day $at",
            'weekly' => 'every ' . self::WEEKDAYS[$s['weekday']] . " $at",
            'monthly' => "on day {$s['day']} of each month $at",
            'custom' => 'on the cron line ' . self::esc($s['cron']),
        };
        // With no list to count: what the mode says
        $count = $list->count() ?? ($s['mode'] === 'all' ? 'all' : 'the selected');
        $wait = $this->area === 'plugins' ? ', <strong>' . ($s['delay'] === 0 ? 'with no wait' : "after a {$s['delay']} day wait") . '</strong>' : '';
        return ["<h2>Updates <strong>$count</strong> $things <strong>$when</strong>$wait.$paused</h2>", $more];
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

    /** How each outcome shows, on its tile and on a card: its class and Font Awesome icon. Trouble is named in this order */
    public const OUTCOME_LOOK = ['needs attention' => ['aung-alert', 'exclamation-triangle'], 'not updated' => ['aung-warn', 'minus-circle'],
        'could not check' => ['aung-warn', 'question-circle'], 'updated' => ['aung-good', 'check-circle']];
    /** How many names with trouble the panel tells: the tiles' popups have them all */
    private const TOLD = 3;

    /** @return array{string, string} this area's last scheduled run as its record tells it, but for a result that waited for a later try: its time, or why there is none to show; then its tiles and the names with trouble */
    private function lastRun(Choices $list): array
    {
        $state = Report::kept($this->area);
        $run = $state->data;
        if (!$run && !$state->unreadable) return ['<span>None yet</span>', ''];
        if (!is_int($run['time'] ?? null) || !is_array($run['counts'] ?? null) || !is_array($run['lines'] ?? null) || !is_string($run['ended'] ?? null)) {
            return ['<span class="orange-text">' . self::esc($state->file) . ' could not be read</span>', ''];
        }
        [$names, $tried] = $this->names($run, $list);
        $tiles = '';
        $ran = $this->ran() . ', ' . date('l j F, H:i', $run['time']);
        // The record's counts are those of its own lines: with a result shown as a later run's, the names are counted
        foreach (Report::OUTCOMES as $outcome) $tiles .= self::tile($outcome, $tried ? count($names[$outcome] ?? []) : (int)($run['counts'][$outcome] ?? 0), $names[$outcome] ?? [], $ran);
        // A run with no outcome has nothing in its tiles: its last line says why
        $told = $names || $tried ? self::told($names) : '<p>Its log ended with: ' . self::esc($run['ended']) . '</p>';
        return ['<span>' . date(self::DATE, $run['time']) . '</span>', "<div class=\"aung-counts\">$tiles</div>$told"];
    }

    /** @return array{array<string, list<array{string, string, string}>>, bool} each outcome's names in $run, in its order, as [title, reason, picture], a line that names no outcome left out; then whether a result that waited for a later try is among its lines */
    private function names(array $run, Choices $list): array
    {
        $titles = is_array($run['titles'] ?? null) ? $run['titles'] : [];
        $results = Report::results($this->area);
        $names = [];
        $tried = false;
        foreach (array_filter($run['lines'], 'is_string') as $line) {
            [$name, $outcome, $reason] = Report::parse($line);
            // A result that waited for a later try shows what the runs since made of it, also when that is nothing
            if ($outcome !== null && str_contains($reason, Report::NEXT_TRY)) {
                $tried = true;
                [$outcome, $reason] = $results[$name] ?? [null, ''];
            }
            // A missing picture keeps its place, so the names line up
            if ($outcome !== null) $names[$outcome][] = [is_string($titles[$name] ?? null) ? $titles[$name] : $name, $reason, $list->pictureOf($name) ?: '<span class="aung-pic aung-nopic"></span>'];
        }
        return [$names, $tried];
    }

    /** What the panel calls its run, always the schedule's: a later run for named containers shows on its cards and in the Log tab, a later try of failed pulls in the tiles too */
    private function ran(): string
    {
        return count(Report::records($this->area)) > 1 ? 'Last scheduled run' : 'Last run';
    }

    /** One outcome's count over its label, with a popup of its $names, and of which run ($ran), when there are any */
    private static function tile(string $outcome, int $count, array $names, string $ran): string
    {
        [$look, $icon] = self::OUTCOME_LOOK[$outcome];
        $class = $count === 0 ? 'aung-zero' : $look;
        // The count and its label in their own box: what the tile says, apart from its popup
        $num = "<div class=\"aung-num\"><strong>$count</strong> <span>" . ucfirst($outcome) . '</span></div>';
        if (!$names) return "<div class=\"aung-tile $class\">$num</div> ";
        $items = [];
        foreach ($names as [$title, $reason, $picture]) {
            $why = $reason === '' ? '' : ' <span>' . self::esc($outcome === 'updated' ? "Updated $reason" : ucfirst($reason)) . '</span>';
            $items[] = "<li>$picture <div><b>" . self::esc($title) . "</b>$why</div></li>";
        }
        return "<div class=\"aung-tile $class\" tabindex=\"0\">$num <div class=\"aung-tpop\"><div class=\"aung-tpop-head\"><i class=\"fa fa-$icon\" aria-hidden=\"true\"></i>"
            . " <div><b>$count " . self::esc($outcome) . '</b> <span>' . $ran . '</span></div></div> <ul>' . implode(' ', $items) . '</ul></div></div> ';
    }

    /** The first names with trouble and why, the worst first; the tiles' popups have them all */
    private static function told(array $names): string
    {
        $told = [];
        foreach (self::OUTCOME_LOOK as $outcome => [$look]) {
            if ($outcome === 'updated') continue;
            foreach ($names[$outcome] ?? [] as [$title, $reason]) $told[] = "<p class=\"$look\">" . self::esc($title . ($reason === '' ? '' : ": $reason")) . '</p>';
        }
        $more = count($told) - self::TOLD;
        return implode(' ', array_slice($told, 0, self::TOLD)) . ($more > 0 ? " <p>and $more more</p>" : '');
    }

    /** How long ago $time was: minutes, then hours, then days by the server's calendar */
    public static function ago(int $time): string
    {
        $seconds = time() - $time;
        if ($seconds < 3600) return self::count(max(1, intdiv($seconds, 60)), 'minute') . ' ago';
        if ($seconds < 86400) return self::count(intdiv($seconds, 3600), 'hour') . ' ago';
        $days = self::days($time, time());
        return $days === 1 ? 'yesterday' : "$days days ago";
    }

    /** When $time comes: today, tomorrow or in N days by the server's calendar, or at the next run once it has passed */
    public static function until(int $time): string
    {
        if ($time <= time()) return 'at the next run';
        $days = self::days(time(), $time);
        return match ($days) { 0 => 'today', 1 => 'tomorrow', default => "in $days days" };
    }

    /** Whole days from the server's calendar day of $from to that of $to */
    private static function days(int $from, int $to): int
    {
        $day = fn(int $time) => (new \DateTimeImmutable("@$time"))->setTimezone(new \DateTimeZone(date_default_timezone_get()))->setTime(0, 0);
        return $day($from)->diff($day($to))->days;
    }

    private static function count(int $n, string $unit): string
    {
        return $n === 1 ? "1 $unit" : "$n {$unit}s";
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
