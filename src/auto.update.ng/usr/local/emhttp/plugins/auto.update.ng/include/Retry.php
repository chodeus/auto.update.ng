<?php
namespace AutoUpdateNG;

/** The later tries of the pulls that fail in a scheduled Docker run: each is a run of its own for those containers, so no run waits under the lock. Report.php, Lock.php and Entry.php must be loaded first. */
final class Retry
{
    /** How many later runs try a failed pull again */
    public const TRIES = 2;
    /** Seconds from a run whose pull failed to the run that tries it again. Not a whole hour: a run at a full hour would try again at one, the minute most schedules share */
    public const WAIT = 4200;
    /** Seconds a later try leaves after a run it waited for, and after the last record a run for named containers kept: see turn() */
    private const QUIET = 10;
    /** The argument start() gives a later try's run: no container's name starts with a dash */
    private const ARGUMENT = '/^--retry=(\d{1,10}),([1-9])$/D';

    /** $script: the Docker run's own; $origin: when the scheduled run started; $try: 0 for that run, else which later try this is */
    private function __construct(private string $script, private int $origin, private int $try) {}

    /** The scheduled run's own, which started at $started */
    public static function first(string $script, int $started): self
    {
        return new self($script, $started, 0);
    }

    /** A later try's, from the argument start() gave its run, which it takes off $args. Null when $args does not start with one */
    public static function from(string $script, array &$args): ?self
    {
        if (!preg_match(self::ARGUMENT, (string)($args[0] ?? ''), $m)) return null;
        array_shift($args);
        return new self($script, (int)$m[1], (int)$m[2]);
    }

    /** True for a later try, false for the scheduled run */
    public function later(): bool
    {
        return $this->try > 0;
    }

    /** Waits its turn, an hour at most: until no Docker run goes, QUIET seconds after one it waited for and after the last record a run for named containers kept */
    public function turn(): void
    {
        $job = basename($this->script);
        // The window of an update the page started asks for its run every 3 seconds: it must see that run end before this one starts
        $quiet = time() - (int)@filemtime(Report::kept('docker', true)->file);
        for ($i = 0; $i < 3600 && ($quiet = Lock::held($job) ? 0 : $quiet + 1) <= self::QUIET; $i++) sleep(1);
    }

    /** True when a scheduled run newer than the one these tries belong to has kept its record: what that run could not pull is its own to try again */
    public function superseded(): bool
    {
        $time = Report::kept('docker')->data['time'] ?? null;
        return is_int($time) && $time > $this->origin;
    }

    /** Of $names, the containers the schedule still updates as $settings (the saved docker group) has it: it can change between two tries */
    public static function wanted(array $names, array $settings): array
    {
        if ($settings['schedule'] === 'off') return [];
        return $settings['mode'] === 'all' ? $names : array_values(array_intersect($names, $settings['selected']));
    }

    /** Leaves a process that starts the next try for $names after WAIT seconds. @return ?int when that is; null when there are no names, no try is left or no process was started */
    public function start(array $names): ?int
    {
        if (!$names || $this->try >= self::TRIES) return null;
        $due = time() + self::WAIT;
        $pid = Entry::detached('sh', '-c', 'sleep "$0" && exec "$@"', (string)self::WAIT, $this->script, "--retry=$this->origin," . ($this->try + 1), ...$names);
        return $pid > 0 ? $due : null;
    }
}
