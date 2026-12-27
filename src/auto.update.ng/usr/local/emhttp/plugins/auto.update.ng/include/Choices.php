<?php
namespace AutoUpdateNG;

/** The containers or plugins a tab of the settings page lists, each with its switch, or a container with its policy. Every name and note is escaped here. */
final class Choices
{
    // For each list: its icon, what its filter looks in, and what it calls one row
    private const WORDS = ['Containers' => ['box', 'name or image', 'container'], 'Plugins' => ['plug', 'name', 'plugin']];
    // A container's state as Unraid's Docker page draws it (DockerContainers.php)
    private const STATES = [
        'started' => '<i class="fa fa-play started green-text" aria-hidden="true"></i> ',
        'paused' => '<i class="fa fa-pause paused orange-text" aria-hidden="true"></i> ',
        'stopped' => '<i class="fa fa-square stopped red-text" aria-hidden="true"></i> ',
    ];
    /** Unraid's own picture for a container with none (DockerContainers.php) */
    private const QUESTION = '/plugins/dynamix.docker.manager/images/question.png';
    private const READY = ['aung-ready', 'cloud-download', 'update ready'];
    /** Plugins::status() but update ready, as Unraid's Plugins page colours it (ShowPlugins.php) */
    private const PLUGIN_FLAGS = ['up-to-date' => ['green-text', 'check'], 'need check' => ['orange-text', 'flash'],
        'update incompatible' => ['warning', 'exclamation-triangle'], 'update validation failed' => ['warning', 'exclamation-triangle'], 'not available' => ['orange-text', 'unlink']];
    /** How a note shows, by whether it asks the user for something: its class and Font Awesome icon */
    private const NOTES = [false => ['aung-info', 'info-circle'], true => ['aung-warn', 'exclamation-triangle']];
    /** How the lists show: settings.js keeps the choice in a cookie, as Unraid's Docker page keeps its view */
    private const VIEWS = ['compact' => 'Compact', 'detail' => 'Detail'];
    private const VIEW_COOKIE = 'auto_update_ng_view';
    /** How many rows a run can update, how many it updates as saved, and how many this server has */
    private int $can = 0;
    private int $on = 0;
    private int $here = 0;
    /** How many containers have a policy that only notifies */
    private int $told = 0;

    /**
     * notes: [text, whether it asks for something]; stack: the Compose project a container is of; status: for flag(); apply: '' with no update to apply; facts: [label, value, class]. $rows is null with $problem
     * @param ?list<array{name: string, title: string, state: string, version: string, can: bool, on: bool, chosen: bool, own?: string, action?: string, notes: list<array{string, bool}>, picture: string, status: array{string, string, string}, apply: string, facts: list<array{string, string, string}>, link: string, description: string, stack?: string}> $rows
     * @param array<string, array{string, string, int}> $results Report::results() of the last run
     */
    private function __construct(private string $title, private array $settings, private ?array $rows, private string $problem = '', private array $results = [])
    {
        if ($rows === null) return;
        foreach ($rows as $row) {
            $this->here++;
            $this->can += (int)$row['can'];
            $this->on += (int)$row['on'];
            $this->told += (int)($row['can'] && ($row['action'] ?? '') === 'notify');
        }
    }

    /** The picture a row shows for $name, for the summary's popups; '' when the list has no such row (one removed since the run) */
    public function pictureOf(string $name): string
    {
        foreach ($this->rows ?? [] as $row) if ($row['name'] === $name) return $row['picture'];
        return '';
    }

    /** "N of M": how many of this server's containers or plugins a run updates. Null when there is no list */
    public function count(): ?string
    {
        return $this->rows === null ? null : "$this->on of $this->here";
    }

    /** How many containers a run only notifies of */
    public function told(): int
    {
        return $this->told;
    }

    /** Docker's containers by name (natural, no case), as getDockerContainers() returns them, with what the Docker run does not update */
    public static function containers(Docker $docker, Versions $versions, array $settings): self
    {
        if (!$docker->running()) return new self('Containers', $settings, null, 'Docker is not running, so the container list cannot be read. Runs do nothing until Docker is back.');
        $containers = $docker->containers();
        if ($containers === null) return new self('Containers', $settings, null, "Docker's container list could not be read.");
        $policies = new Policies($settings);
        $byPolicy = $settings['mode'] === 'policies';
        $rows = [];
        foreach ($containers as $c) {
            $name = (string)$c['Name'];
            $why = Docker::notUpdatable($c);
            $policy = $policies->of($name);
            $action = $policy['action'] ?? 'missing';
            // One the user selected, or chose a policy for, and no run can update asks for something; any other is a fact
            $selected = in_array($name, $settings['selected'], true);
            $chosen = $byPolicy ? $policies->chosen($name) && $action !== 'never' : $selected;
            $notes = $why === null ? [] : [["Not updated here: $why" . (isset($c['ComposeProject']) ? " (Compose project {$c['ComposeProject']})" : ''), $chosen]];
            // Unraid names the owner, or ??? when Docker has no container with the Id
            $owner = str_starts_with((string)$c['NetworkMode'], 'container:') ? substr($c['NetworkMode'], 10) : null;
            if ($owner !== null) $notes[] = ['Uses the network of ' . ($owner === '???' ? 'a container that is gone' : $owner), $owner === '???'];
            if ($why === null && $policy === null) $notes[] = ['Not updated: the policy chosen for it is not in the list any more. Choose one', true];
            if ($why === null && $policy !== null && Policies::timed($policy)) array_push($notes, ...self::waits($docker, $versions, $c, $policy));
            foreach (['before', 'after'] as $kind) {
                if (is_file(Hooks::DIR . "/$kind/$name")) $notes[] = ["Own script $kind its update", false];
            }
            $state = $c['Running'] ? ($c['Paused'] ? 'paused' : 'started') : 'stopped';
            $status = self::dockerStatus($c);
            // Only a container a run can update has the link: the rest has its status as words
            $apply = $why === null && $status === self::READY ? self::apply('docker', $name, $name) : '';
            // The usual manager is told in Compact alone. The class aung-facts: settings.js's filter looks in it
            $facts = [['Image', (string)$c['Image'], 'aung-facts'], match (true) {
                isset($c['ComposeProject']) => ['Managed by', "Compose ({$c['ComposeProject']})", ''],
                $c['Manager'] === 'dockerman' => ['Managed by', 'Unraid template', 'aung-compact-only'],
                default => ['Managed by', '3rd party', ''],
            }];
            $rows[] = ['name' => $name, 'title' => $name, 'state' => $state, 'version' => '', 'can' => $why === null, 'on' => $why === null && $action === 'auto', 'chosen' => $selected,
                'own' => $settings['assigned'][$name] ?? '', 'action' => $action, 'notes' => $notes,
                'picture' => self::picture($c['Picture'], self::QUESTION), 'status' => $status, 'apply' => $apply, 'facts' => $facts, 'link' => '', 'description' => '', 'stack' => (string)($c['ComposeProject'] ?? '')];
        }
        return new self('Containers', $settings, $rows, '', Report::results('docker'));
    }

    /** @return list<array{string, bool}> what waits for a container whose policy waits or only notifies, and why it may not wait as the policy says */
    private static function waits(Docker $docker, Versions $versions, array $c, array $policy): array
    {
        $notes = [];
        $days = $policy['days'];
        $installs = $policy['action'] === 'auto';
        $only = $installs ? $docker->onlyNewest($c) : null;
        // Docker pulls for this one, whoever makes it again
        $pulls = $only !== null && $docker->templatePulls($c['Template']);
        if ($pulls) $notes[] = ['A wait cannot hold it for sure: it is set to --pull=always', true];
        if ($c['Updated'] === 'true') return $notes;
        $image = $docker->inspect((string)$c['Name'])['Image'] ?? null;
        $digests = $image === null ? null : $docker->digestsOf($image);
        $newer = $digests === null ? [] : $versions->newer($c['Image'], $image, $digests);
        if (!$newer) return $notes;
        if ($only !== null) $newer = array_slice($newer, -1);
        if ($only !== null && !$pulls) $notes[] = ["Takes only the newest version, once that one has waited: $only", false];
        // The newest that has waited is the one to install, or to tell. With none, the oldest is the next
        $waited = Versions::waited($newer, $days, time());
        $next = $waited[0] ?? $newer[0];
        $version = 'Version ' . Versions::short($next['digest']);
        $notes[] = [$waited && !$installs ? "$version is out: its policy only notifies" : "$version waits: " . ($installs ? 'due ' : 'its notification is due ') . Page::until(Versions::due($next, $days)), false];
        return $notes;
    }

    /** @return array{string, string, string} Unraid's own update status of a container for flag(), as its Docker page words it (DockerContainers.php) */
    private static function dockerStatus(array $c): array
    {
        if (str_ends_with((string)$c['NetworkMode'], ':???')) return ['orange-text', 'flash', 'rebuild ready'];
        if ($c['Manager'] !== 'dockerman') return ['', 'docker', isset($c['ComposeProject']) ? 'Compose' : '3rd Party'];
        return match ($c['Updated']) {
            'true' => ['green-text', 'check', 'up-to-date'],
            'false' => self::READY,
            default => ['orange-text', 'unlink', 'not available'],
        };
    }

    private static function flag(string $colour, string $icon, string $words): string
    {
        return "<span class=\"$colour\"><i class=\"fa fa-$icon fa-fw\" aria-hidden=\"true\"></i> $words</span>";
    }

    /** What a link of class aung-apply carries: settings.js shows $alert, when there is one, then starts the update */
    private static function apply(string $kind, string $name, string $title, string $alert = ''): string
    {
        return " data-kind=\"$kind\" data-name=\"" . Page::esc($name) . '" data-title="' . Page::esc($title) . ($alert === '' ? '' : '" data-alert="' . Page::esc($alert)) . '"';
    }

    /** The picture Unraid's own page shows beside a name: its .png, else its icon font, else $generic */
    private static function picture(string $icon, string $generic): string
    {
        $icon = $icon === '' ? $generic : $icon;
        if (str_ends_with($icon, '.png')) return '<img class="aung-pic" src="' . Page::esc($icon) . "\" alt=\"\" onerror=\"this.onerror=null;this.src='$generic'\">";
        $class = str_starts_with($icon, 'icon-') ? $icon : 'fa ' . (str_starts_with($icon, 'fa-') ? $icon : "fa-$icon");
        return '<i class="aung-pic ' . Page::esc($class) . '" aria-hidden="true"></i>';
    }

    /** The installed plugins in A to Z order of the names Unraid's Plugins page shows, with what the plugin run does not update and each newer version that waits */
    public static function plugins(Plugins $plugins, State $seen, array $settings): self
    {
        $rows = [];
        foreach ($plugins->installed(false) as $name => $file) {
            $plg = Plugins::attributes($file);
            $plugin = Plugins::folder($plg, $name);
            $can = $plugins->checkable($file);
            $chosen = in_array($name, $settings['selected'], true);
            $notes = $can ? [] : [['Not updated here: ' . Plugins::NO_ADDRESS, $chosen]];
            if ($name === PluginRun::OURS) $notes[] = ['Goes last when it is updated', false];
            // Only a run that updates the plugin installs what waits; never a version Unraid's check refuses now
            $updated = $can && ($settings['mode'] === 'all' || $chosen);
            foreach ($updated ? PluginRun::waiting($seen->data[$name] ?? null, $plg['version'] ?? '') : [] as $v) {
                $refused = $v['version'] === $plugins->refused($name);
                $notes[] = ["Version {$v['version']} waits: " . ($refused ? "Unraid's check refused it" : 'due ' . Page::until(PluginRun::due($v, $settings['delay']))), $refused];
            }
            $status = $plugins->status($name, $plg);
            $ready = $status === 'update ready';
            $title = Plugins::title($plugin);
            $facts = [['File', $name, 'aung-facts']];
            if (($plg['author'] ?? '') !== '') $facts[] = ['Author', $plg['author'], ''];
            $support = $plg['support'] ?? '';
            $rows[] = ['name' => $name, 'title' => $title, 'state' => '', 'version' => ($plg['version'] ?? '') ?: 'unknown', 'can' => $can, 'on' => $updated, 'chosen' => $chosen, 'notes' => $notes,
                'picture' => self::picture(Plugins::icon($plugin, $plg['icon'] ?? ''), Plugins::GENERIC),
                'status' => $ready ? self::READY : [...self::PLUGIN_FLAGS[$status], $status], 'apply' => $ready ? self::apply('plugin', $name, $title, Plugins::alert($plg)) . ($name === PluginRun::OURS ? ' data-last' : '') : '',
                'facts' => $facts, 'link' => preg_match('~^https?://~', $support) ? $support : '', 'description' => Plugins::description($plugin, $title)];
        }
        usort($rows, fn(array $a, array $b) => strnatcasecmp($a['title'], $b['title']));
        return new self('Plugins', $settings, $rows, '', Report::results('plugins'));
    }

    /** The list under its title and count, or why there is no list */
    public function html(): string
    {
        [$icon, $in, $one] = self::WORDS[$this->title];
        $view = self::view();
        $title = "<section class=\"aung-choices aung-$view\"><h3><span>" . Page::icon($icon) . "$this->title</span>";
        // A saved name with no row goes back as it is: a container removed for now keeps its choice
        $kept = '';
        $docker = isset($this->settings['policies']);
        $names = array_column($this->rows ?? [], 'name');
        foreach (array_diff($this->settings['selected'], $names) as $name) $kept .= '<input type="hidden" name="selected" value="' . Page::esc($name) . '">';
        foreach ($docker ? array_diff_key($this->settings['assigned'], array_flip($names)) : [] as $name => $id) $kept .= '<input type="hidden" name="policy" data-name="' . Page::esc((string)$name) . '" value="' . Page::esc($id) . '">';
        if ($this->rows === null) return "$title</h3> <p class=\"aung-problem\">$this->problem</p>$kept</section>";
        $mode = $this->settings['mode'];
        [$items, $stacks] = $this->items($mode);
        if ($stacks !== '') $in = 'name, image or stack';
        // The count's words under each mode; %d is how many
        $words = ['all' => "All $this->can that can be updated", 'selected' => "%d of $this->here selected"] + ($docker ? ['policies' => "%d of $this->here updated automatically"] : []);
        $data = '';
        foreach ($words as $key => $text) $data .= " data-$key=\"$text\"";
        // settings.js keeps the count in step from these texts. The class lock keeps Unraid's own script off the filter
        $title .= " <span class=\"aung-count\" role=\"status\"$data>" . str_replace('%d', (string)$this->on, $words[$mode]) . '</span></h3>';
        if ($this->rows) $title .= '<div class="aung-find">' . Page::icon('search') . "<input type=\"text\" class=\"aung-filter lock\" placeholder=\"Filter by $in\" aria-label=\"Filter by $in\">" . self::updateAll($one, $docker) . self::views($view) . '</div>';
        return "$title<ul>$items</ul>$stacks<p class=\"aung-none\" hidden>No $one matches that filter.</p>$kept</section>";
    }

    /** @return array{string, string} the cards of what Unraid names no Compose project for, those no run can update last, then each project's under its name, projects by name: '' for a part with no card */
    private function items(string $mode): array
    {
        [$rows, $of] = [$this->rows, []];
        usort($rows, fn(array $a, array $b) => $b['can'] <=> $a['can']);
        foreach ($rows as $row) $of[$row['stack'] ?? ''][] = $this->row($row, $mode);
        $own = implode('', $of[''] ?? []);
        unset($of['']);
        if (!$of) return [$own, ''];
        // A project named by digits alone is an integer key
        uksort($of, fn(int|string $a, int|string $b) => strnatcasecmp((string)$a, (string)$b));
        $stacks = '';
        foreach ($of as $name => $cards) {
            $many = count($cards);
            $stacks .= "<div class=\"aung-stack\" style=\"--aung-many:$many\"><h5>" . Page::esc((string)$name) . ' <span>' . $many . ($many === 1 ? ' container' : ' containers') . '</span></h5><ul>' . implode('', $cards) . '</ul></div>';
        }
        // Unraid names a project only where Compose is the manager, so no run updates these
        return [$own, '<div class="aung-stacks"><h4>Compose stacks <span>Not updated here: update them where you manage them</span></h4>' . $stacks . '</div>'];
    }

    /** Updates every card that is shown, is on and has an Update now button: settings.js counts them, and shows it when there are any */
    private static function updateAll(string $one, bool $docker): string
    {
        return '<a class="exec aung-update-all" href="#" title="Update every ' . $one . ' shown here that is switched on' . ($docker ? ', or has a policy other than Never update,' : '') . ' and has an Update now button" hidden>'
            . '<i class="fa fa-cloud-download" aria-hidden="true"></i> <span>Update all</span></a>';
    }

    /** The saved view; Detail for a browser with none */
    private static function view(): string
    {
        $view = $_COOKIE[self::VIEW_COOKIE] ?? '';
        return is_string($view) && isset(self::VIEWS[$view]) ? $view : 'detail';
    }

    /** Compact or Detail, for both tabs. The class lock keeps Unraid's own script from turning Done into Reset */
    private static function views(string $view): string
    {
        $out = '<span class="aung-mode aung-view" role="radiogroup" aria-label="View" data-cookie="' . self::VIEW_COOKIE . '">';
        foreach (self::VIEWS as $value => $text) {
            $out .= "<label><input type=\"radio\" class=\"lock\" name=\"view\" value=\"$value\"" . ($value === $view ? ' checked' : '') . "><span>$text</span></label>";
        }
        return "$out</span>";
    }

    /** One card: the title and its switch over the state and Unraid's status, a container's policy under them in place of the switch, the picture, and its details: a popup in Compact, part of the card in Detail (the sheet) */
    private function row(array $row, string $mode): string
    {
        $chosen = $row['chosen'];
        [$name, $title] = [Page::esc($row['name']), Page::esc($row['title'])];
        // A row that cannot be updated keeps a live switch only while it is selected: to take it out
        // Under Policies it does not show, and is on for each container whose policy does something: the card's looks and Update all go by it
        $on = match ($mode) {
            'all' => $row['can'],
            'selected' => $chosen,
            'policies' => $row['can'] && !in_array($row['action'], ['never', 'missing'], true),
        };
        $switch = $on ? ' checked' : '';
        if ($mode !== 'selected' || !($row['can'] || $chosen)) $switch .= ' disabled';
        if ($chosen) $switch .= ' data-chosen';
        $switch = ' <label' . ($mode === 'policies' ? ' hidden' : '') . "><input type=\"checkbox\" role=\"switch\" name=\"selected\" value=\"$name\" aria-label=\"Update $title\"$switch></label>";
        [$result, $sign] = $this->result($row['name']);
        // The last run's trouble first, else the first note that asks for something, else the first note
        if ($sign === null && $row['notes']) $sign = self::NOTES[max(array_column($row['notes'], 1))];
        $words = self::flag(...$row['status']);
        // Compact has the status as the link that applies the update; Detail has it as words, and a button below
        $status = $row['apply'] === '' ? $words : "<a class=\"exec aung-apply aung-compact-only\" href=\"#\" title=\"Apply this update now\"{$row['apply']}>"
            . "<i class=\"fa fa-cloud-download fa-fw\" aria-hidden=\"true\"></i> update ready</a> <span class=\"aung-detail-only\">$words</span>";
        // A space between the parts: text read out of the page (a screen reader, a copy) keeps its words apart
        return '<li' . ($row['can'] ? '' : ' class="aung-not"') . "><div class=\"aung-main\"><div class=\"aung-head\"><strong title=\"$title\">$title</strong>"
            . "$switch</div>"
            . ' <div class="aung-line">' . ($row['state'] !== '' ? '<span class="aung-state">' . self::STATES[$row['state']] . "{$row['state']}</span> " : '')
            . '<span class="aung-side">' . ($row['version'] === '' ? '' : '<span class="aung-version">' . Page::esc($row['version']) . '</span> ') . "$status</span>"
            . ($sign === null ? '' : " <span class=\"aung-flag aung-compact-only $sign[0]\" tabindex=\"0\" role=\"img\" aria-label=\"Notes for $title\"><i class=\"fa fa-$sign[1]\" aria-hidden=\"true\"></i></span>")
            // After the text, and before the popup it opens: Tab goes from it to the popup's links
            . '</div>' . $this->policy($row, $mode, $name, $title) . "</div> <span class=\"aung-picbox\">{$row['picture']}<span class=\"aung-open aung-compact-only\" tabindex=\"0\" role=\"img\" aria-label=\"Details of $title\"></span></span> "
            . $this->details($row, $words, $result) . '</li>';
    }

    /** The policy of a container, to choose, which shows under Policies; '' for a plugin, and for a container no run can update unless one was chosen for it */
    private function policy(array $row, string $mode, string $name, string $title): string
    {
        if (!isset($row['own']) || !($row['can'] || $row['own'] !== '')) return '';
        $default = array_column($this->settings['policies'], 'name', 'id')[$this->settings['default']];
        return ' <label class="aung-policy"' . ($mode === 'policies' ? '' : ' hidden') . "><span>Policy</span> <select name=\"policy\" data-name=\"$name\" aria-label=\"Policy of $title\">"
            . PolicyEditor::options($this->settings['policies'], $row['own'], $default) . '</select></label>';
    }

    /** What a card has to tell beyond its two lines. No <strong> here: settings.js's filter reads the title as the row's first one */
    private function details(array $row, string $status, string $result): string
    {
        $out = '<div class="aung-pop"><div class="aung-pop-head aung-compact-only">' . $row['picture'] . ' <div class="aung-pop-title">' . Page::esc($row['title']) . '</div></div>';
        if ($row['description'] !== '') $out .= ' <p class="aung-pop-desc"><span>' . Page::esc($row['description']) . '</span></p>';
        $out .= ' <div class="aung-pop-facts"><dl>';
        foreach ($row['facts'] as [$label, $value, $class]) $out .= "<dt>$label:</dt> <dd class=\"$class\">" . Page::esc($value) . '</dd> ';
        $version = $row['version'] === '' ? '' : '<dt>Version:</dt> <dd class="aung-compact-only">' . Page::esc($row['version']) . '</dd> ';
        $out .= "$version<dt>Status:</dt> <dd class=\"aung-compact-only\">$status</dd></dl>";
        $foot = [];
        if ($row['apply'] !== '') $foot[] = "<a class=\"exec aung-apply aung-pop-update\" href=\"#\"{$row['apply']}><i class=\"fa fa-cloud-download\" aria-hidden=\"true\"></i> Update now</a>";
        if ($row['link'] !== '') $foot[] = '<a class="aung-pop-link" href="' . Page::esc($row['link']) . '" target="_blank" rel="noopener">Support thread <i class="fa fa-external-link" aria-hidden="true"></i></a>';
        $out .= ($foot ? ' <div class="aung-pop-foot">' . implode(' ', $foot) . '</div>' : '') . '</div>';
        foreach ($row['notes'] as [$note, $act]) {
            [$class, $icon] = self::NOTES[$act];
            $out .= " <p class=\"aung-note $class\"><i class=\"fa fa-$icon\" aria-hidden=\"true\"></i> " . Page::esc($note) . '.</p>';
        }
        return $out . ($result === '' ? '' : " $result") . '</div>';
    }

    /** @return array{string, ?array{string, string}} the last run's word on $name (its outcome, how long ago, its reason), '' with none, and its sign's class and icon, null when it went well */
    private function result(string $name): array
    {
        if (!isset($this->results[$name])) return ['', null];
        [$outcome, $reason, $time] = $this->results[$name];
        $look = Page::OUTCOME_LOOK[$outcome];
        // "Updated from 1 to 2, 2 days ago"; "Not updated, 2 days ago: pull failed"
        $updated = $outcome === 'updated';
        $text = ucfirst($outcome) . ($updated && $reason !== '' ? " $reason" : '') . ', ' . Page::ago($time) . (!$updated && $reason !== '' ? ": $reason" : '');
        return ["<p class=\"aung-result $look[0]\"><span>Last run</span> " . Page::esc($text) . '</p>', $updated ? null : $look];
    }
}
