<?php
namespace AutoUpdateNG;

/** The user's hook scripts on the flash: hooks/before-all, hooks/after-all, hooks/before/<container>, hooks/after/<container>. */
final class Hooks
{
    public const DIR = '/boot/config/plugins/auto.update.ng/hooks';
    private const OUTPUT = Lock::DIR . '/hook.out';

    public function __construct(private Report $report, private string $dir = self::DIR) {}

    /** Runs one hook and waits for it. True when there is no such file or it ended with status 0; a failure is logged here. */
    public function run(string $kind, string $name = ''): bool
    {
        $file = "$this->dir/$kind" . ($name === '' ? '' : "/$name");
        if (!is_file($file)) return true;
        $label = trim("$kind hook $name");
        if (!is_dir(Lock::DIR)) @mkdir(Lock::DIR, 0755, true);
        // bash: the flash carries no execute bit. A file, not a pipe: a process the script leaves running would keep a pipe open.
        // A new file each time: a process an earlier hook left behind still writes to the old one
        @unlink(self::OUTPUT);
        $argument = $name === '' ? '' : ' ' . escapeshellarg($name);
        exec('/bin/bash ' . escapeshellarg($file) . "$argument > " . escapeshellarg(self::OUTPUT) . ' 2>&1 < /dev/null', $none, $status);
        if ($status === 0) {
            $this->report->log("$label: done");
            return true;
        }
        // PHP keeps the size it saw for an earlier hook's output
        clearstatcache(true, self::OUTPUT);
        $tail = (string)@file_get_contents(self::OUTPUT, false, null, max(0, (int)@filesize(self::OUTPUT) - 300));
        $lines = array_filter(array_map('trim', explode("\n", $tail)), 'strlen');
        $this->report->log("$label: ended with status $status" . ($lines ? ': ' . end($lines) : ''));
        return false;
    }
}
