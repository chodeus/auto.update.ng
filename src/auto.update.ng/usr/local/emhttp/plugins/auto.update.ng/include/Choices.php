<?php
namespace AutoUpdateNG;

/** The containers or plugins a tab of the settings page lists, each with its switch. Every name and note is escaped here. */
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
    /** Plugins::status() as Unraid's Plugins page colours it (ShowPlugins.php) */
    private const PLUGIN_FLAGS = ['up-to-date' => ['green-text', 'check'], 'update ready' => ['orange-text', 'flash'], 'need check' => ['orange-text', 'flash'],
        'update incompatible' => ['warning', 'exclamation-triangle'], 'update validation failed' => ['warning', 'exclamation-triangle'], 'not available' => ['orange-text', 'unlink']];
    /** How many rows a run can update, how many it updates as saved, and how many this server has */
    private int $can = 0;
    private int $on = 0;
    private int $here = 0;

    /**
     * @param ?list<array{name: string, title: string, state: string, detail: string, can: bool, notes: list<string>, picture: string, status: string}> $rows null with $problem: there is no list
     * @param array<string, array{string, string, int}> $results Report::results() of the last run
     */
    private function __construct(private string $title, private array $settings, private ?array $rows, private string $problem = '', private array $results = [])
    {
        if ($rows === null) return;
        $all = $settings['mode'] === 'all';
        foreach ($rows as $row) {
            $this->here++;
            $this->can += (int)$row['can'];
            $this->on += (int)($row['can'] && ($all || in_array($row['name'], $settings['selected'], true)));
        }
    }

    /** "N of M": how many of this server's containers or plugins a run updates. Null when there is no list */
    public function count(): ?string
    {
        return $this->rows === null ? null : "$this->on of $this->here";
    }

    /** Docker's containers by name (natural, no case), as getDockerContainers() returns them, with what the Docker run does not update */
    public static function containers(Docker $docker, array $settings): self
    {
        if (!$docker->running()) return new self('Containers', $settings, null, 'Docker is not running, so the container list cannot be read. Runs do nothing until Docker is back.');
        $containers = $docker->containers();
        if ($containers === null) return new self('Containers', $settings, null, "Docker's container list could not be read.");
        $rows = [];
        foreach ($containers as $c) {
            $name = (string)$c['Name'];
            $why = Docker::notUpdatable($c);
            $notes = $why === null ? [] : ["Not updated here: $why" . (isset($c['ComposeProject']) ? " (Compose project {$c['ComposeProject']})" : '')];
            // Unraid names the owner, or ??? when Docker has no container with the Id
            $owner = str_starts_with((string)$c['NetworkMode'], 'container:') ? substr($c['NetworkMode'], 10) : null;
            if ($owner !== null) $notes[] = 'Uses the network of ' . ($owner === '???' ? 'a container that is gone' : $owner);
            foreach (['before', 'after'] as $kind) {
                if (is_file(Hooks::DIR . "/$kind/$name")) $notes[] = "Own script $kind its update";
            }
            $state = $c['Running'] ? ($c['Paused'] ? 'paused' : 'started') : 'stopped';
            $rows[] = ['name' => $name, 'title' => $name, 'state' => $state, 'detail' => (string)$c['Image'], 'can' => $why === null, 'notes' => $notes,
                'picture' => self::picture($c['Picture'], self::QUESTION), 'status' => self::dockerStatus($c, $why === null)];
        }
        return new self('Containers', $settings, $rows, '', Report::results('docker'));
    }

    /** Unraid's own update status of a container, as its Docker page words it (DockerContainers.php); apply update only where $can: Unraid's update could change it */
    private static function dockerStatus(array $c, bool $can): string
    {
        if (str_ends_with((string)$c['NetworkMode'], ':???')) return self::flag('orange-text', 'flash', 'rebuild ready');
        if ($c['Manager'] !== 'dockerman') return self::flag('', 'docker', isset($c['ComposeProject']) ? 'Compose' : '3rd Party');
        return match ($c['Updated']) {
            'true' => self::flag('green-text', 'check', 'up-to-date'),
            'false' => self::flag('orange-text', 'flash', 'update ready') . ($can ? self::update('docker', (string)$c['Name'], (string)$c['Name']) : ''),
            default => self::flag('orange-text', 'unlink', 'not available'),
        };
    }

    private static function flag(string $colour, string $icon, string $words): string
    {
        return "<span class=\"$colour\"><i class=\"fa fa-$icon fa-fw\" aria-hidden=\"true\"></i> $words</span>";
    }

    /** Unraid's "apply update" link under its update-ready flag (DockerContainers.php): settings.js asks Unraid's question, shows $alert, then runs Unraid's update */
    private static function update(string $kind, string $name, string $title, string $alert = ''): string
    {
        return "<a class=\"exec aung-apply\" href=\"#\" data-kind=\"$kind\" data-name=\"" . Page::esc($name) . '" data-title="' . Page::esc($title)
            . ($alert === '' ? '' : '" data-alert="' . Page::esc($alert)) . '"><i class="fa fa-cloud-download fa-fw" aria-hidden="true"></i> apply update</a>';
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
            $notes = $can ? [] : ['Not updated here: ' . Plugins::NO_ADDRESS];
            if ($name === PluginRun::OURS) $notes[] = 'Goes last when it is updated';
            // Only a run that updates the plugin installs what waits; never a version Unraid's check refuses now
            $updated = $can && ($settings['mode'] === 'all' || in_array($name, $settings['selected'], true));
            foreach ($updated ? PluginRun::waiting($seen->data[$name] ?? null) : [] as $v) {
                $notes[] = "Version {$v['version']} waits: " . ($v['version'] === $plugins->refused($name) ? "Unraid's check refused it" : 'due ' . Page::until(PluginRun::due($v, $settings['delay'])));
            }
            [$colour, $icon] = self::PLUGIN_FLAGS[$status = $plugins->status($name, $plg)];
            $title = Plugins::title($plugin);
            $rows[] = ['name' => $name, 'title' => $title, 'state' => '', 'detail' => $name, 'can' => $can, 'notes' => $notes,
                'picture' => self::picture(Plugins::icon($plugin, $plg['icon'] ?? ''), Plugins::GENERIC),
                'status' => '<span class="aung-version">' . Page::esc(($plg['version'] ?? '') ?: 'unknown') . '</span>' . self::flag($colour, $icon, $status)
                    . ($status === 'update ready' ? self::update('plugin', $name, $title, Plugins::alert($plg)) : '')];
        }
        usort($rows, fn(array $a, array $b) => strnatcasecmp($a['title'], $b['title']));
        return new self('Plugins', $settings, $rows, '', Report::results('plugins'));
    }

    /** The list under its title and count, or why there is no list */
    public function html(): string
    {
        [$icon, $in, $one] = self::WORDS[$this->title];
        $title = '<section class="aung-choices"><h3><span>' . Page::icon($icon) . "$this->title</span>";
        // A saved name with no row goes back as it is: a container removed for now keeps its choice
        $kept = '';
        foreach (array_diff($this->settings['selected'], array_column($this->rows ?? [], 'name')) as $name) $kept .= '<input type="hidden" name="selected" value="' . Page::esc($name) . '">';
        if ($this->rows === null) return "$title</h3> <p class=\"aung-problem\">$this->problem</p>$kept</section>";
        $all = $this->settings['mode'] === 'all';
        $items = implode('', array_map(fn(array $row): string => $this->row($row, $all), $this->rows));
        [$every, $of] = ["All $this->can that can be updated", " of $this->here selected"];
        // settings.js keeps the count in step from the two texts. The class lock keeps Unraid's own script off the filter
        $title .= " <span class=\"aung-count\" role=\"status\" data-all=\"$every\" data-of=\"$of\">" . ($all ? $every : $this->on . $of) . '</span></h3>';
        if ($this->rows) $title .= '<div class="aung-find">' . Page::icon('search') . "<input type=\"text\" class=\"aung-filter lock\" placeholder=\"Filter by $in\" aria-label=\"Filter by $in\"></div>";
        return "$title<ul>$items</ul><p class=\"aung-none\" hidden>No $one matches that filter.</p>$kept</section>";
    }

    /** One row: its switch and picture, its title, state, detail, notes and last result, then Unraid's update status */
    private function row(array $row, bool $all): string
    {
        $chosen = in_array($row['name'], $this->settings['selected'], true);
        [$name, $title] = [Page::esc($row['name']), Page::esc($row['title'])];
        // A row that cannot be updated keeps a live switch only while it is selected: to take it out
        $switch = ($all ? $row['can'] : $chosen) ? ' checked' : '';
        if ($all || !($row['can'] || $chosen)) $switch .= ' disabled';
        if ($chosen) $switch .= ' data-chosen';
        $out = '<li' . ($row['can'] ? '' : ' class="aung-not"') . "><label><input type=\"checkbox\" role=\"switch\" name=\"selected\" value=\"$name\" aria-label=\"Update $title\"$switch></label>"
            . "{$row['picture']} <div class=\"aung-main\"><strong>$title</strong>";
        if ($row['state'] !== '') $out .= ' <span class="aung-state">' . self::STATES[$row['state']] . "{$row['state']}</span>";
        if ($row['detail'] !== '') $out .= ' <div class="aung-facts"><span>' . Page::esc($row['detail']) . '</span></div>';
        foreach ($row['notes'] as $note) $out .= ' <div class="aung-note">' . Page::esc($note) . '.</div>';
        return $out . $this->result($row['name']) . "</div> <div class=\"aung-side\">{$row['status']}</div></li>";
    }

    /** The last run's word on $name: its outcome, how long ago, and its reason */
    private function result(string $name): string
    {
        if (!isset($this->results[$name])) return '';
        [$outcome, $reason, $time] = $this->results[$name];
        $class = ['updated' => ' aung-good', 'needs attention' => ' aung-alert', 'could not check' => ' aung-warn'][$outcome] ?? '';
        // "Updated from 1 to 2, 2 days ago"; "Not updated, 2 days ago: pull failed"
        $text = ucfirst($outcome) . ($outcome === 'updated' && $reason !== '' ? " $reason" : '') . ', ' . Page::ago($time) . ($outcome !== 'updated' && $reason !== '' ? ": $reason" : '');
        return " <div class=\"aung-result$class\">" . Page::esc($text) . '</div>';
    }
}
