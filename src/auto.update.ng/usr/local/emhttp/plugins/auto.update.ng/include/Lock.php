<?php
namespace AutoUpdateNG;

/** One run of a script at a time, by a pid file. No file lock is kept: a process a hook leaves behind would inherit it and hold it. */
final class Lock
{
    public const DIR = '/var/run/auto.update.ng';

    /** False when another live process of $script holds the lock. @throws \RuntimeException when the lock cannot be kept */
    public static function take(string $script, string $dir = self::DIR): bool
    {
        if (!is_dir($dir) && !@mkdir($dir, 0755, true) && !is_dir($dir)) throw new \RuntimeException("$dir cannot be made");
        // Two starts in the same second take turns here; closed again before any child process starts
        $guard = @fopen("$dir/$script.guard", 'c');
        if (!$guard || !flock($guard, LOCK_EX)) throw new \RuntimeException("$dir/$script.guard cannot be locked");
        $held = self::held($script, $dir);
        $kept = $held || @file_put_contents("$dir/$script.pid", (string)getmypid()) !== false;
        fclose($guard);
        if (!$kept) throw new \RuntimeException("$dir/$script.pid cannot be written");
        return !$held;
    }

    /** True while a live process of $script, other than this one, holds the lock */
    public static function held(string $script, string $dir = self::DIR): bool
    {
        $holder = trim((string)@file_get_contents("$dir/$script.pid"));
        return ctype_digit($holder) && (int)$holder !== getmypid() && str_contains((string)@file_get_contents("/proc/$holder/cmdline"), $script);
    }

    /** Seconds since the holder took the lock, or null when that cannot be read */
    public static function age(string $script, string $dir = self::DIR): ?int
    {
        $taken = @filemtime("$dir/$script.pid");
        return $taken === false ? null : time() - $taken;
    }
}
