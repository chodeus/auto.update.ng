<?php
namespace AutoUpdateNG;

/** The only file that runs Unraid's plugin and language scripts or reads the folders they keep. A language pack is lang-<name>.xml. */
final class Plugins
{
    private const SCRIPTS = '/usr/local/emhttp/plugins/dynamix.plugin.manager/scripts/';
    // Unraid's script leaves these two out of its own check: the OS is not a plugin to update
    private const OS = ['unRAIDServer.plg', 'unRAIDServer-.plg'];
    private const OUTPUT = Lock::DIR . '/plugin.out';
    private const DOCROOT = '/usr/local/emhttp';
    private const MARKDOWN = self::DOCROOT . '/webGui/include/MarkdownExtra.inc.php';
    // Hidden by HTML's rendering rules in a browser with scripts on (Unraid's pages need them), so left out before a README is read; inline display:none is undisplayed()'s
    private const UNSEEN = '//*[@hidden or contains(" script style template noscript title datalist noembed noframes rp video audio iframe canvas ", concat(" ", name(), " "))] | //dialog[not(@open)] | //details[not(@open)]/node()[not(self::summary[not(preceding-sibling::summary)])]';
    // A browser starts a line at each of these
    private const BLOCKS = '//*[contains(" p div h1 h2 h3 h4 h5 h6 ul ol li dl dt dd table caption tr td th blockquote pre hr center section article header footer main aside nav figure figcaption details summary address form fieldset legend ", concat(" ", name(), " "))]';
    // A README's first text names the plugin by its line in the heading that holds it, else the bold text, else the page
    private const HEADING = 'ancestor::*[self::h1 or self::h2 or self::h3 or self::h4 or self::h5 or self::h6][1]';
    private const BOLD = 'ancestor::*[self::strong or self::b][1]';
    /** Unraid's Plugins page's picture for a .png icon it cannot find (ShowPlugins.php) */
    public const GENERIC = '/plugins/dynamix.plugin.manager/images/dynamix.plugin.manager.png';

    /** Has Unraid download the newest file of every installed plugin, and of every pack when asked. False when a script ended with an error. */
    public function check(bool $packs): bool
    {
        foreach ($packs ? ['plugin', 'language'] : ['plugin'] as $script) {
            exec(escapeshellarg(self::SCRIPTS . $script) . ' checkall 2>&1', $said, $status);
            if ($status !== 0) return false;
        }
        return true;
    }

    /** @return array<string, string> each installed plugin's name.plg, and each pack's when asked => the file it is installed from, the OS left out */
    public function installed(bool $packs): array
    {
        $out = [];
        foreach (glob('/var/log/plugins/' . ($packs ? '{*.plg,lang-*.xml}' : '*.plg'), GLOB_BRACE) ?: [] as $link) {
            $file = @readlink($link);
            if ($file !== false && !in_array(basename($link), self::OS, true)) $out[basename($link)] = $file;
        }
        return $out;
    }

    /** The attributes of a .plg's PLUGIN element, read once as Unraid's Plugins page reads them from 7.4 (PluginHelpers.php); none when it cannot be read */
    public static function attributes(string $file): array
    {
        $xml = @simplexml_load_file($file, null, LIBXML_NOCDATA);
        return $xml === false ? [] : array_map('strval', iterator_to_array($xml->attributes()));
    }

    /** The name Unraid's Plugins page gives an installed name.plg, from its attributes, for its folder: the .plg's own name, else the file's */
    public static function folder(array $plg, string $name): string
    {
        return ($plg['name'] ?? '') ?: basename($name, '.plg');
    }

    /** The name Unraid's Plugins page shows for an installed name.plg read from $file; a pack keeps its file name */
    public static function shown(string $file, string $name): string
    {
        return str_ends_with($name, '.plg') ? self::title(self::folder(self::attributes($file), $name)) : $name;
    }

    /** The name Unraid's Plugins page shows for the plugin whose folder is $name: the line of the heading, bold text or page holding the first text its README shows there; else $name */
    public static function title(string $name): string
    {
        $page = self::shownText((string)@file_get_contents(self::DOCROOT . "/plugins/$name/README.md"));
        if ($page === null) return $name;
        foreach ($page->query('//body//text()') as $text) {
            if (self::blank($text->textContent)) continue;
            $holder = $page->query(self::HEADING, $text)->item(0) ?? $page->query(self::BOLD, $text)->item(0) ?? $page->query('//body')->item(0);
            // The text before it there is blank: its first line with text holds it
            foreach (explode("\n", $holder->textContent) as $line) {
                if (!self::blank($line)) return self::name($line);
            }
        }
        return $name;
    }

    /** $readme as Unraid's Plugins page shows it, without what a browser hides, a line break at each <br> and block; null when Markdown() cannot render it */
    private static function shownText(string $readme): ?\DOMXPath
    {
        try {
            // The Markdown() Unraid's Plugins page renders a README with (ShowPlugins.php), from the file Unraid's pages load (PageBuilder.php)
            @include_once self::MARKDOWN;
            $html = @\Markdown($readme);
        } catch (\Throwable) {
            // No Markdown(), or a PCRE limit that hands its typed code a false: Unraid's own page cannot show this README either
            return null;
        }
        $dom = new \DOMDocument();
        @$dom->loadHTML('<?xml encoding="UTF-8"><body>' . self::decodedNames($html) . '</body>');
        $page = new \DOMXPath($dom);
        foreach ($page->query(self::UNSEEN) as $unseen) $unseen->parentNode->removeChild($unseen);
        foreach ($page->query('//*[@style]') as $styled) {
            if (self::undisplayed($styled->getAttribute('style'))) $styled->parentNode->removeChild($styled);
        }
        foreach ($page->query('//br') as $br) $br->parentNode->replaceChild($dom->createTextNode("\n"), $br);
        foreach ($page->query(self::BLOCKS) as $block) {
            $block->parentNode->insertBefore($dom->createTextNode("\n"), $block);
            $block->appendChild($dom->createTextNode("\n"));
        }
        return $page;
    }

    /** $html with each entity name decoded once, here: libxml before 2.14 knows only HTML 4's names */
    private static function decodedNames(string $html): string
    {
        return (string)preg_replace_callback('~&[A-Za-z][A-Za-z0-9]*;~', fn(array $name): string => strtr(
            // What it gives is escaped again: a <, >, &, " or ' as a reference, a tab or line break as a number, so neither ends an attribute
            htmlspecialchars(html_entity_decode($name[0], ENT_QUOTES | ENT_HTML5, 'UTF-8')),
            ["\t" => '&#9;', "\n" => '&#10;']
        ), $html);
    }

    /** Whether the style attribute $style hides its element: the last display it sets, of the !important ones if any, is none */
    private static function undisplayed(string $style): bool
    {
        preg_match_all('~(?:^|;)\s*display\s*:\s*([^;!]*?)\s*(!\s*important\s*)?(?=;|$)~i', $style, $displays, PREG_SET_ORDER);
        $important = array_filter($displays, fn(array $display): bool => isset($display[2]));
        $last = array_pop($important) ?? array_pop($displays);
        return $last !== null && strcasecmp($last[1], 'none') === 0;
    }

    /** $line as a name: plain(), without a run of Markdown's marks standing alone at either end (** Name **), so _Foo keeps its _ */
    private static function name(string $line): string
    {
        return (string)preg_replace('~^(?:[*_]+ )+|(?: [*_]+)+$~', '', self::plain($line));
    }

    /** $text with each run of white space (a no-break space too: the u flag) as one space, none at its ends */
    private static function plain(string $text): string
    {
        return trim(preg_replace('~\s+~u', ' ', $text));
    }

    /** Whether $text shows nothing but white space and Markdown's marks a renderer left (** **, ****) */
    private static function blank(string $text): bool
    {
        return trim(self::plain($text), ' *_') === '';
    }

    /** The picture Unraid's Plugins page shows for the plugin $name: a .png path from the docroot, or an icon font's name (ShowPlugins.php, icon() of PluginHelpers.php) */
    public static function icon(string $name, string $icon): string
    {
        if ($icon !== '' && !str_ends_with($icon, '.png')) return $icon;
        $image = preg_split('/[\._\- ]/', $name)[0];
        $paths = $icon !== '' ? ["plugins/$name/images/$icon", "plugins/$name/$icon"] : ["plugins/$name/images/$name.png", "plugins/$name/$name.png", "plugins/$name/images/$image.png", "plugins/$name/$image.png"];
        foreach ($paths as $path) {
            if (is_file(self::DOCROOT . "/$path")) return "/$path";
        }
        return $icon !== '' ? self::GENERIC : '/webGui/images/plg.png';
    }

    /** Unraid's own update status of an installed name.plg, as its Plugins page judges it from its last check (ShowPlugins.php): update validation failed, up-to-date, update ready, update incompatible, need check or not available */
    public function status(string $name, array $attributes): string
    {
        // Unraid 7.4's check refused a newer version and put the installed .plg back
        if (strcmp((string)(self::marker($name)['version'] ?? ''), $attributes['version'] ?? '') > 0) return 'update validation failed';
        $url = $attributes['pluginURL'] ?? '';
        $new = '/tmp/plugins/' . basename($url);
        if ($url === '' || !is_file($new)) return 'not available';
        if (strcmp((string)(self::attributes($new)['version'] ?? ''), $attributes['version'] ?? '') > 0) return $this->refusal($new) === null ? 'update ready' : 'update incompatible';
        // Unraid takes a check older than a day as out of date
        return filectime($new) > time() - 86400 ? 'up-to-date' : 'need check';
    }

    /** The alert of the newer .plg Unraid's check downloaded, read as Unraid's `plugin alert` reads it (scripts/plugin); '' for none */
    public static function alert(array $attributes): string
    {
        $xml = @simplexml_load_file('/tmp/plugins/' . basename($attributes['pluginURL'] ?? ''), null, LIBXML_NOCDATA);
        return $xml === false ? '' : trim((string)$xml->ALERT);
    }

    /** Whether Unraid lists $name (name.plg) as installed */
    public static function has(string $name): bool
    {
        return @readlink("/var/log/plugins/$name") !== false;
    }

    /** The file Unraid's check downloaded for $name, or null: both its checks remove the file when the download fails */
    public function checked(string $name): ?string
    {
        $file = "/tmp/plugins/$name";
        return is_file($file) ? $file : null;
    }

    /** @return array{string, string, string} Unraid's script for this file, and its words for the version and for the address it checks */
    private static function words(string $file): array
    {
        return str_ends_with($file, '.xml') ? ['language', 'Version', 'LanguageURL'] : ['plugin', 'version', 'pluginURL'];
    }

    /** One value of a file as Unraid's script reads it, or null when the file has none */
    private function attribute(string $attribute, string $file): ?string
    {
        exec(escapeshellarg(self::SCRIPTS . self::words($file)[0]) . ' ' . escapeshellarg($attribute) . ' ' . escapeshellarg($file) . ' 2>/dev/null', $said, $status);
        return $status === 0 ? trim(implode("\n", $said)) : null;
    }

    public function version(string $file): ?string
    {
        return $this->attribute(self::words($file)[1], $file);
    }

    /** Why a plugin checkable() says no to is not updated: the run's log and the settings page say it */
    public const NO_ADDRESS = 'its .plg names no address to check for updates';

    /** Whether Unraid's check asks anyone about it */
    public function checkable(string $file): bool
    {
        return (bool)$this->attribute(self::words($file)[2], $file);
    }

    /** Why Unraid's update would refuse this .plg on this server, or null: its own two tests. A pack has no such limits */
    public function refusal(string $file): ?string
    {
        if (str_ends_with($file, '.xml')) return null;
        $min = $this->attribute('min', $file);
        $max = $this->attribute('max', $file) ?: $this->attribute('Unraid', $file);
        if (!$min && !$max) return null;
        $unraid = (string)(@parse_ini_file('/etc/unraid-version')['version'] ?? '');
        if ($unraid === '') return 'has Unraid version limits, and /etc/unraid-version cannot be read';
        if ($min && version_compare($unraid, $min, '<')) return "needs Unraid $min or newer";
        return $max && version_compare($unraid, $max, '>') ? "is for Unraid $max or older" : null;
    }

    /** What Unraid's check wrote when it refused the newest .plg of $name, or null. Unraid writes it from 7.4.0: before, the check shows the plugin up to date */
    private static function marker(string $name): ?array
    {
        $marker = json_decode((string)@file_get_contents("/tmp/plugins/$name.invalid"), true);
        return is_array($marker) ? $marker : null;
    }

    /** @return ?array{string, string} why Unraid's check refused the newest .plg of $name and its own words, or null */
    public function invalid(string $name): ?array
    {
        $marker = self::marker($name);
        if ($marker === null) return null;
        $version = $marker['version'] ?? null;
        $summary = $marker['summary'] ?? null;
        return is_string($version) && is_string($summary) ? ["Unraid's check refused version $version", $summary] : ["Unraid's check refused its newest version", ''];
    }

    /** The version Unraid's check refused for $name, or null. The check puts the installed .plg back in the place of the refused one */
    public function refused(string $name): ?string
    {
        $version = self::marker($name)['version'] ?? null;
        return is_string($version) ? $version : null;
    }

    /** What Unraid's own test said against a .plg's downloads, or null: each file it names with a hash still downloads and matches */
    public function fault(string $file): ?string
    {
        exec(escapeshellarg(self::SCRIPTS . 'plugin') . ' validate ' . escapeshellarg($file) . ' 2>&1', $said, $status);
        return $status === 0 ? null : (preg_replace('/^plugin: /', '', trim((string)end($said))) ?: 'it failed');
    }

    /** Unraid's own update of $name to its newest file, or to $older, a plugin's .plg of ours. @return string the last line its script said itself: its hooks print too */
    public function update(string $name, ?string $older = null): string
    {
        $script = escapeshellarg(self::SCRIPTS . self::words($name)[0]);
        $pack = str_ends_with($name, '.xml');
        // Unraid's update only installs the newest: its hook checks again first. Its install takes a newer file as an update
        $command = $older === null ? 'update ' . escapeshellarg($pack ? substr($name, 5, -4) : $name) : 'install ' . escapeshellarg($older);
        // A file, not a pipe: a process the install leaves running would keep a pipe open. A new file each time, as in Hooks
        @unlink(self::OUTPUT);
        exec("$script $command > " . escapeshellarg(self::OUTPUT) . ' 2>&1 < /dev/null');
        clearstatcache(true, "/var/log/plugins/$name");
        // Unraid unlists a pack before it installs the new one. After a failure its boot command lists the old one again
        if ($pack && !is_link("/var/log/plugins/$name")) exec("$script install " . escapeshellarg("/boot/config/plugins/$name") . ' > /dev/null 2>&1 < /dev/null');
        preg_match_all('/^' . self::words($name)[0] . ': (.+)$/m', str_replace("\r", "\n", (string)@file_get_contents(self::OUTPUT)), $own);
        return trim((string)end($own[1]));
    }
}
