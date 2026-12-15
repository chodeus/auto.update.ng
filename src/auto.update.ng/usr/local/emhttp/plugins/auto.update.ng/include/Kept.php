<?php
namespace AutoUpdateNG;

/** The .plg of each plugin version that waits, on the flash: Unraid has only the newest, and only until its next check. */
final class Kept
{
    public const DIR = State::DIR . '/waiting';

    /** Where a version's .plg is kept. Unraid's installer takes the plugin's name from the file's name */
    public static function file(string $name, string $version): string
    {
        return self::DIR . '/' . md5("$name $version") . "/$name";
    }

    /** Keeps $plg as this version's, again when its author published it again under the same number. False when the flash did not take it */
    public static function keep(string $name, string $version, string $plg): bool
    {
        $file = self::file($name, $version);
        if (is_file($file) && md5_file($file) === md5_file($plg)) return true;
        return (is_dir(dirname($file)) || @mkdir(dirname($file), 0777, true)) && @copy($plg, "$file.tmp") && @rename("$file.tmp", $file);
    }

    /** Deletes every kept file that $wanted does not name. @param array<string, list<string>> $wanted name.plg => its versions that wait */
    public static function sweep(array $wanted): void
    {
        $keep = [];
        foreach ($wanted as $name => $versions) {
            foreach ($versions as $version) $keep[self::file((string)$name, $version)] = true;
        }
        foreach (glob(self::DIR . '/*/*') ?: [] as $file) {
            if (isset($keep[$file])) continue;
            @unlink($file);
            @rmdir(dirname($file));
        }
    }
}
