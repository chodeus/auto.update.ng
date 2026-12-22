<?php
namespace AutoUpdateNG;

/** A plugin's README.md as Unraid's Plugins page shows it (ShowPlugins.php renders it with Markdown()), read for the name it gives the plugin */
final class Readme
{
    private const MARKDOWN = '/usr/local/emhttp/webGui/include/MarkdownExtra.inc.php';
    // Never shown in a browser with scripts on (Unraid's pages need them), whatever a README's CSS says
    private const UNSHOWN = '//template | //noscript | //noembed | //video | //audio | //iframe | //canvas | //*[translate(@hidden, "UNTILFOD", "untilfod") = "until-found"] | //details[not(@open)]/node()[not(self::summary[not(preceding-sibling::summary)])]';
    // Hidden by HTML's rendering rules unless the element's own style gives it another display
    private const HIDDEN = '@hidden or contains(" script style title datalist noframes rp ", concat(" ", name(), " ")) or (self::dialog and not(@open))';
    // css-display-3's display values: one of these alone, or words of the next three as isDisplay() allows
    private const KEYWORDS = ['none', 'contents', 'inline-block', 'inline-table', 'inline-flex', 'inline-grid', 'table-row-group', 'table-header-group', 'table-footer-group', 'table-row', 'table-cell', 'table-column-group', 'table-column', 'table-caption', 'ruby-base', 'ruby-text', 'ruby-base-container', 'ruby-text-container', 'inherit', 'initial', 'unset', 'revert', 'revert-layer'];
    private const OUTSIDE = ['block', 'inline', 'run-in'];
    private const INSIDE = ['flow', 'flow-root', 'table', 'flex', 'grid', 'ruby'];
    private const ITEM = ['list-item'];
    // A browser starts a line at each of these
    private const BLOCKS = '//*[contains(" p div h1 h2 h3 h4 h5 h6 ul ol li dl dt dd table caption tr td th blockquote pre hr center section article header footer main aside nav figure figcaption details summary address form fieldset legend ", concat(" ", name(), " "))]';
    // A README's first text names the plugin by its line in the heading that holds it, else the bold text, else the page
    private const HEADING = 'ancestor::*[self::h1 or self::h2 or self::h3 or self::h4 or self::h5 or self::h6][1]';
    private const BOLD = 'ancestor::*[self::strong or self::b][1]';

    /** The line of the heading, bold text or page holding the first text $readme shows on Unraid's Plugins page; null when it shows none or Markdown() cannot render it */
    public static function title(string $readme): ?string
    {
        $page = self::shownText($readme);
        if ($page === null) return null;
        foreach ($page->query('//body//text()') as $text) {
            if (self::blank($text->textContent)) continue;
            $holder = $page->query(self::HEADING, $text)->item(0) ?? $page->query(self::BOLD, $text)->item(0) ?? $page->query('//body')->item(0);
            // The text before it there is blank: its first line with text holds it
            foreach (explode("\n", $holder->textContent) as $line) {
                if (!self::blank($line)) return self::name($line);
            }
        }
        return null;
    }

    /** What $readme shows on Unraid's Plugins page after the title $title, on one line: at most $max characters, then … where it is cut; '' when it shows nothing more */
    public static function description(string $readme, string $title, int $max = 320): string
    {
        $text = self::plain(self::shownText($readme)?->query('//body')->item(0)?->textContent ?? '');
        // The title leads the text, maybe after marks title() skips, often with a dash or a colon after it; a . * or _ only standing alone (*.mkv keeps it)
        foreach ($title === '' ? [] : [$text, (string)preg_replace('~^[\s*_]+~', '', $text)] as $lead) {
            if (mb_stripos($lead, $title) !== 0) continue;
            // By character, never by byte: it may be UTF-8
            $text = preg_replace('~^(?:[\s\-–—·:|]+|[.*_]+(?=[\s\-–—·:|]|$))+~u', '', mb_substr($lead, mb_strlen($title)));
            break;
        }
        $text = mb_strtoupper(mb_substr($text, 0, 1)) . mb_substr($text, 1);
        if (mb_strlen($text) <= $max) return $text;
        $cut = mb_substr($text, 0, $max);
        return preg_replace('~[\s,;:.\-]+$~u', '', mb_substr($cut, 0, mb_strrpos($cut, ' ') ?: $max)) . '…';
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
        foreach ($page->query(self::UNSHOWN) as $unshown) $unshown->parentNode->removeChild($unshown);
        foreach ($page->query('//*[@style or ' . self::HIDDEN . ']') as $element) {
            $display = self::display($element->getAttribute('style'));
            // revert and revert-layer give back the display HTML's rules give it
            $hidden = $display === null || str_starts_with($display, 'revert') ? $page->evaluate('boolean(self::*[' . self::HIDDEN . '])', $element) : $display === 'none';
            if ($hidden) $element->parentNode->removeChild($element);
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

    /** The display the style attribute $style gives its element, lowercase: its last valid one, an !important one before any other; null when it gives none */
    private static function display(string $style): ?string
    {
        // A comment, closed or not, is a space, and a string holds no declaration
        $style = (string)preg_replace_callback('~/\*.*?(?:\*/|\z)|"(?:[^"\\\\\n]|\\\\.)*"|\'(?:[^\'\\\\\n]|\\\\.)*\'~s', fn(array $token): string => $token[0][0] === '/' ? ' ' : '""', $style);
        preg_match_all('~(?:^|;)\s*display\s*:\s*([a-z-]+(?:\s+[a-z-]+)*)\s*(!\s*important\s*)?(?=;|\z)~i', $style, $declarations, PREG_SET_ORDER);
        [$display, $important] = [null, false];
        foreach ($declarations as $declaration) {
            $value = strtolower((string)preg_replace('~\s+~', ' ', $declaration[1]));
            if (self::isDisplay($value) && (isset($declaration[2]) || !$important)) [$display, $important] = [$value, isset($declaration[2])];
        }
        return $display;
    }

    /** Whether $value, lowercase with single spaces, is a display CSS accepts: a keyword, or at most one outside, inside and list-item word, the inside flow or flow-root beside list-item */
    private static function isDisplay(string $value): bool
    {
        if (in_array($value, self::KEYWORDS, true)) return true;
        $words = explode(' ', $value);
        $kinds = array_map(fn(array $kind): int => count(array_intersect($words, $kind)), [self::OUTSIDE, self::INSIDE, self::ITEM]);
        $inside = array_intersect($words, self::INSIDE);
        return array_sum($kinds) === count($words) && max($kinds) <= 1 && ($kinds[2] === 0 || array_diff($inside, ['flow', 'flow-root']) === []);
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
}
