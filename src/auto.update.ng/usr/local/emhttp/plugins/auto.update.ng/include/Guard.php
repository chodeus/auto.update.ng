<?php
namespace AutoUpdateNG;

/** Never both: while ca.update.applications is installed, this plugin updates nothing. It never removes or changes the other plugin. */
final class Guard
{
    public const OTHER = 'ca.update.applications';
    public const LINE = 'Auto Update NG is paused: ' . self::OTHER . ' is still installed, and only one of the two may run updates';

    public static function paused(): bool
    {
        return Plugins::has(self::OTHER . '.plg');
    }
}
