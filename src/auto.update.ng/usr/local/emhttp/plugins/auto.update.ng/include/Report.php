<?php
namespace AutoUpdateNG;

/** One run's log lines and outcomes. Unraid's Wrappers.php must be loaded first (my_logger). */
final class Report
{
    public const OUTCOMES = ['updated', 'not updated', 'needs attention', 'could not check'];
    private const NOTIFY = '/usr/local/emhttp/webGui/scripts/notify';
    /** The most lines of a run that its record keeps for the Log tab: the last ones */
    public const LOG_LINES = 1000;
    /** @var array<string, list<string>> outcome => its lines */
    private array $lines = [];
    private int $started;
    /** @var list<string> every line the run logged */
    private array $logged = [];
    /** Where each line also goes while the run holds its lock, or null */
    private ?string $live = null;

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

    /** Records one of OUTCOMES for a container or plugin, and logs it */
    public function add(string $outcome, string $name, string $reason = ''): void
    {
        $line = trim((string)preg_replace('/\s+/', ' ', "$name: $outcome" . ($reason === '' ? '' : ": $reason")));
        $this->lines[$outcome][] = $line;
        $this->log($line);
    }

    /** The file a run of $group ('docker' or 'plugins') leaves for the settings page */
    public static function kept(string $group): State
    {
        return new State(State::DIR . "/last-run-$group.json");
    }

    /** Leaves the run for the settings page: when it started, each outcome's count, the outcome lines, its last log line and its log */
    public function keep(State $file): void
    {
        $counts = [];
        foreach (self::OUTCOMES as $outcome) $counts[$outcome] = count($this->lines[$outcome] ?? []);
        $run = ['time' => $this->started, 'counts' => $counts, 'lines' => array_merge(...array_values($this->lines)),
            'ended' => (string)end($this->logged), 'log' => array_slice($this->logged, -self::LOG_LINES)];
        if (!$file->save($run)) $this->log("$file->file could not be written: the settings page does not show this run");
    }

    /** The summary line, and one Unraid notification when $notify is on and there is an outcome to tell */
    public function send(bool $notify): void
    {
        $counts = [];
        foreach (self::OUTCOMES as $outcome) {
            if (!empty($this->lines[$outcome])) $counts[] = count($this->lines[$outcome]) . " $outcome";
        }
        if (!$counts) { $this->log("$this->area: nothing to report"); return; }
        $subject = "$this->area: " . implode(', ', $counts);
        $this->log($subject);
        if (!$notify) return;
        $level = match (true) {
            !empty($this->lines['needs attention']) => 'alert',
            !empty($this->lines['not updated']), !empty($this->lines['could not check']) => 'warning',
            default => 'normal',
        };
        $command = escapeshellarg(self::NOTIFY) . ' -e ' . escapeshellarg("Auto Update NG: $this->area") . ' -s ' . escapeshellarg($subject)
            . ' -d ' . escapeshellarg(implode('; ', array_merge(...array_values($this->lines)))) . ' -i ' . escapeshellarg($level);
        exec("$command 2>&1", $said, $status);
        if ($status !== 0) $this->log('the notification could not be sent: ' . implode(' ', $said));
    }
}
