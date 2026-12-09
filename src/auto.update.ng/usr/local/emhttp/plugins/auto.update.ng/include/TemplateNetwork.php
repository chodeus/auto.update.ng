<?php
namespace AutoUpdateNG;

/** Which network a template gives Docker when Unraid runs it (xmlToVar and xmlToCommand in Unraid's Helpers.php) */
final class TemplateNetwork
{
    private const MENTION = '/--net(work)?(=|\s|$)/';
    // docker run's long options that take no value (`docker run --help`, Docker 29.9): any other one without "=" takes the next word
    private const SWITCHES = ['--detach', '--help', '--init', '--interactive', '--no-healthcheck', '--oom-kill-disable', '--privileged',
        '--publish-all', '--quiet', '--read-only', '--rm', '--sig-proxy', '--tty', '--use-api-socket'];

    /** The network, "container:vpn" or "bridge" say; null when a network option in Extra Parameters cannot be read for sure */
    public static function of(string $path): ?string
    {
        $xml = @simplexml_load_file($path);
        if ($xml === false) return null;
        // Unraid decodes each value once more after the XML reader (its xml_decode)
        $text = fn($node): string => html_entity_decode((string)$node, ENT_XML1, 'UTF-8');
        $extra = $text($xml->ExtraParams);
        if (preg_match(self::MENTION, $extra)) return self::flag($extra);
        // No word of the option: every Unraid passes the Network field, or the older Networking Mode when that is empty
        return $text($xml->Network) ?: $text($xml->Networking->Mode ?? '');
    }

    /** The X of the one plain word --net=X or --network=X; null when it is quoted, repeated, written another way or another option's value */
    private static function flag(string $extra): ?string
    {
        if (preg_match_all(self::MENTION, $extra) !== 1) return null;
        // Shell words: plain characters, quoted parts and escaped characters. Left over: an open quote, or the shell's own signs.
        $word = '/(?:[^\s\'"\\\\;&|<>()$`]+|\'[^\']*\'|"(?:[^"\\\\]|\\\\.)*"|\\\\.)+/s';
        preg_match_all($word, $extra, $found);
        if (trim((string)preg_replace($word, '', $extra)) !== '') return null;
        foreach ($found[0] as $i => $one) {
            if (!preg_match('/^--net(?:work)?=([A-Za-z0-9_.:-]+)$/', $one, $m)) continue;
            return $i > 0 && self::takesNext($found[0][$i - 1]) ? null : $m[1];
        }
        return null;
    }

    /** True when Docker reads the next word as this word's value: an option without "=" that is not a switch */
    private static function takesNext(string $word): bool
    {
        $bare = str_replace(["'", '"', '\\'], '', $word);
        if (!str_starts_with($bare, '-') || str_contains($bare, '=')) return false;
        // Short options group as Docker's flag parser reads them: -it are switches, -e and -ite take the next word, -uroot holds its own
        if (!str_starts_with($bare, '--')) return (bool)preg_match('/^-[diPqt]*[^diPqt]$/', $bare);
        return !in_array($bare, self::SWITCHES, true);
    }
}
