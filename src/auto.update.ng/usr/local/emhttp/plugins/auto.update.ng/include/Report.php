<?php
namespace AutoUpdateNG;

/** One run's log lines and outcomes. Unraid's Wrappers.php must be loaded first (my_logger). */
final class Report
{
    public const OUTCOMES = ['updated', 'not updated', 'needs attention', 'could not check'];
    /** What a notification counts of each outcome but updated, for one and for more, in the order it lists them */
    private const PROBLEMS = ['needs attention' => ['needs attention', 'need attention'], 'not updated' => ['was not updated', 'were not updated'],
        'could not check' => ['could not be checked', 'could not be checked']];
    /** Where the page and the notification send the user for a tool's own words, which only the log keeps */
    public const LOOK = 'check the Log tab';
    /** How a result's reason goes on while a later run is to try again: that run's record drops the result, and the panel shows what came of it */
    public const NEXT_TRY = ', next try at ';
    /** The settings page, where the Last run panel lists each name: Unraid's bell shows the description alone, and opens this */
    private const LINK = '/Settings/AutoUpdateNG';
    private const NOTIFY = '/usr/local/emhttp/webGui/scripts/notify';
    /** The most lines that a run's record keeps for the Log tab: the last ones */
    public const LOG_LINES = 1000;
    /** @var array<string, list<array{string, string}>> outcome => each name and its reason as the page and the notification show it */
    private array $lines = [];
    /** @var array<string, string> name => the name the page and the notification show for it, where it differs */
    private array $titles = [];
    public readonly int $started;
    /** @var list<string> every line the run logged */
    private array $logged = [];
    /** Where each line also goes while the run holds its lock, or null */
    private ?string $live = null;
    /** Whether end() asked for a notification */
    private bool $wanted = false;
    /** @var ?list<string> the log of the run this one goes on from, null for a run of its own: see resume() */
    private ?array $before = null;

    public function __construct(public readonly string $area)
    {
        $this->started = time();
        // Unraid's Docker client prints its socket error with no line end: every piece of output ends its line
        ob_start(fn(string $piece) => $piece === '' || str_ends_with($piece, "\n") ? $piece : "$piece\n", 1);
    }

    /** One line on stdout and in syslog */
    public function log(string $line): void
    {
        $line = trim((string)preg_replace('/\s+/', ' ', $line));
        $this->logged[] = $line;
        echo "$line\n";
        \my_logger($line, 'auto.update.ng');
        if ($this->live !== null) @file_put_contents($this->live, "$line\n", FILE_APPEND);
    }

    /** The file the run of $group ('docker' or 'plugins') writes its lines to as it goes, for the Log tab: in RAM */
    public static function live(string $group): string
    {
        return Lock::DIR . "/$group.log";
    }

    /** Empties $file, then writes each line there too. Only a run that holds its lock calls it: a second start leaves the file alone */
    public function tee(string $file): void
    {
        if (@file_put_contents($file, '') !== false) $this->live = $file;
        else $this->log("$file could not be written: the Log tab shows this run once it ends");
    }

    /** Records one of OUTCOMES for a container or plugin, and logs it. $detail is a tool's own words: the log keeps them, the rest points to the log */
    public function add(string $outcome, string $name, string $reason = '', string $detail = ''): void
    {
        $shown = self::join($reason, $detail === '' ? '' : self::LOOK);
        $this->lines[$outcome][] = [self::join($name), $shown];
        $this->log(self::join($name, $outcome, $reason, $detail));
    }

    /** Makes this the run that tries again what the last run of $group left for a later try: its record keeps that run's log above its own, and no earlier result that waited for it */
    public function resume(string $group): void
    {
        $records = self::records($group);
        $log = end($records)->data['log'] ?? null;
        $this->before = is_array($log) ? array_values(array_filter($log, 'is_string')) : [];
    }

    /** How many outcomes the run has recorded so far */
    public function count(): int
    {
        return array_sum(array_map('count', $this->lines));
    }

    /** Shows $title for $name in the notification and the Last run panel; the log and each row keep $name */
    public function title(string $name, string $title): void
    {
        if ($title !== $name) $this->titles[$name] = $title;
    }

    /** The parts that are not empty, one space for each run of white space, ": " between them */
    private static function join(string ...$parts): string
    {
        return trim((string)preg_replace('/\s+/', ' ', implode(': ', array_filter($parts, fn(string $part) => trim($part) !== ''))));
    }

    /** @return list<string> each outcome line as "name: outcome" or "name: outcome: reason" */
    private function outcomeLines(): array
    {
        $out = [];
        foreach ($this->lines as $outcome => $lines) {
            foreach ($lines as [$name, $shown]) $out[] = self::join($name, $outcome, $shown);
        }
        return $out;
    }

    /** The file a run of $group ('docker' or 'plugins') leaves for the settings page; $now: the file of a run for named containers (the page's, a later try of failed pulls), which leaves the scheduled run's alone */
    public static function kept(string $group, bool $now = false): State
    {
        return new State(State::DIR . "/last-run-$group" . ($now ? '-now' : '') . '.json');
    }

    /** @return non-empty-list<State> what the last scheduled run of $group kept, then what a run for named containers after it kept */
    public static function records(string $group): array
    {
        $run = self::kept($group);
        $now = self::kept($group, true);
        return ($now->data['time'] ?? 0) > ($run->data['time'] ?? 0) ? [$run, $now] : [$run];
    }

    /** @return array<string, array{string, string, int}> each name in the records() of $group => its last outcome, its reason and when that run started; empty when there is none to read */
    public static function results(string $group): array
    {
        $out = [];
        foreach (self::records($group) as $record) {
            $run = $record->data;
            if (!is_int($run['time'] ?? null) || !is_array($run['lines'] ?? null)) continue;
            // A run for named containers kept every result before it that still holds: what it left out is settled
            if (is_array($run['earlier'] ?? null)) $out = $run['earlier'];
            foreach (array_filter($run['lines'], 'is_string') as $line) {
                [$name, $outcome, $reason] = self::parse($line);
                if ($outcome !== null) $out[$name] = [$outcome, $reason, $run['time']];
            }
        }
        return $out;
    }

    /** @return array{string, ?string, string} a kept outcome line's name, its outcome (null when it names none) and the rest */
    public static function parse(string $line): array
    {
        [$name, $rest] = explode(': ', $line, 2) + [1 => ''];
        foreach (self::OUTCOMES as $outcome) {
            if ($rest === $outcome || str_starts_with($rest, "$outcome: ")) return [$name, $outcome, substr($rest, strlen($outcome) + 2)];
        }
        return [$name, null, $rest];
    }

    /** Leaves the run for the settings page: when it started, each outcome's count, the outcome lines and the titles they show, its last log line and its log; $earlier: the results() before a run for named containers, which results() then reads from its record alone, null for a scheduled run. @return bool false when it could not be written */
    public function keep(State $file, ?array $earlier = null): bool
    {
        $counts = [];
        foreach (self::OUTCOMES as $outcome) $counts[$outcome] = count($this->lines[$outcome] ?? []);
        // A result that waited for this run is this run's to tell, also when it has nothing to tell
        if ($this->before !== null) $earlier = array_filter($earlier ?? [], fn($result) => !is_string($result[1] ?? null) || !str_contains($result[1], self::NEXT_TRY));
        $run = ['time' => $this->started, 'counts' => $counts, 'lines' => $this->outcomeLines()] + ($this->titles ? ['titles' => $this->titles] : [])
            + ['ended' => (string)end($this->logged), 'log' => array_slice([...($this->before ?? []), ...$this->logged], -self::LOG_LINES)] + ($earlier === null ? [] : ['earlier' => $earlier]);
        return $file->save($run);
    }

    /** The summary line; notify() sends the notification when $notify is on */
    public function end(bool $notify): void
    {
        $this->log($this->subject() ?? "$this->area: nothing to report");
        $this->wanted = $notify;
    }

    /** "Area: N outcome, ...", or null when there is no outcome to tell */
    private function subject(): ?string
    {
        $counts = [];
        foreach (self::OUTCOMES as $outcome) {
            if (!empty($this->lines[$outcome])) $counts[] = count($this->lines[$outcome]) . " $outcome";
        }
        return $counts ? "$this->area: " . implode(', ', $counts) : null;
    }

    /** One Unraid notification when end() asked for it and there is an outcome. Entry sends it after keep(): a run that could not be kept says so */
    public function notify(): void
    {
        $subject = $this->subject();
        if (!$this->wanted || $subject === null) return;
        $level = match (true) {
            !empty($this->lines['needs attention']) => 'alert',
            !empty($this->lines['not updated']), !empty($this->lines['could not check']) => 'warning',
            default => 'normal',
        };
        $command = escapeshellarg(self::NOTIFY) . ' -e ' . escapeshellarg("Auto Update NG: $this->area") . ' -s ' . escapeshellarg($subject)
            . ' -d ' . escapeshellarg($this->description()) . ' -m ' . escapeshellarg($this->message()) . ' -i ' . escapeshellarg($level)
            . ' -l ' . escapeshellarg(self::LINK);
        exec("$command 2>&1", $said, $status);
        if ($status !== 0) $this->log('the notification could not be sent: ' . implode(' ', $said));
    }

    /** The notification's one line: how many of each problem, or how many were updated */
    private function description(): string
    {
        $problems = [];
        foreach (self::PROBLEMS as $outcome => [$one, $more]) {
            $count = count($this->lines[$outcome] ?? []);
            if ($count > 0) $problems[] = "$count " . ($count === 1 ? $one : $more);
        }
        if ($problems) return implode(', ', $problems) . '.';
        $count = count($this->lines['updated'] ?? []);
        return $count === 1 ? '1 updated.' : "All $count updated.";
    }

    /** The notification's message: each outcome as a heading and a line per name, problems first. A literal \n is the line break Unraid's notify and agents read */
    private function message(): string
    {
        $groups = [];
        foreach ([...array_keys(self::PROBLEMS), 'updated'] as $outcome) {
            if (empty($this->lines[$outcome])) continue;
            $group = ucfirst($outcome);
            foreach ($this->lines[$outcome] as [$name, $shown]) $group .= '\n• ' . self::join($this->titles[$name] ?? $name, $shown);
            $groups[] = $group;
        }
        return implode('\n\n', $groups);
    }
}
