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
    /** How many rows a run can update, how many it updates as saved, and how many this server has */
    private int $can = 0;
    private int $on = 0;
    private int $here = 0;

    /** @param ?list<array{name: string, state: string, detail: string, can: bool, notes: list<string>}> $rows null with $problem: there is no list */
    private function __construct(private string $title, private array $settings, private ?array $rows, private string $problem = '')
    {
        if ($rows === null) return;
        $all = $settings['mode'] === 'all';
        foreach ($rows as $row) {
            $this->here++;
            $this->can += (int)$row['can'];
            $this->on += (int)($row['can'] && ($all || in_array($row['name'], $settings['selected'], true)));
        }
        // A selected name the server does not have gets a row too
        foreach (array_diff($settings['selected'], array_column($rows, 'name')) as $name) {
            $this->rows[] = ['name' => $name, 'state' => 'missing', 'detail' => '', 'can' => false, 'notes' => ['Not on this server now: your choice is kept']];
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
            $rows[] = ['name' => $name, 'state' => $state, 'detail' => (string)$c['Image'], 'can' => $why === null, 'notes' => $notes];
        }
        return new self('Containers', $settings, $rows);
    }

    /** The installed plugins by name, sorted as getDockerContainers() sorts the containers, with what the plugin run does not update and each newer version a run saw and did not install */
    public static function plugins(Plugins $plugins, State $seen, array $settings): self
    {
        $rows = [];
        $installed = $plugins->installed(false);
        ksort($installed, SORT_NATURAL | SORT_FLAG_CASE);
        foreach ($installed as $name => $file) {
            $can = $plugins->checkable($file);
            $notes = $can ? [] : ['Not updated here: ' . Plugins::NO_ADDRESS];
            if ($name === PluginRun::OURS) $notes[] = 'Goes last when it is updated';
            foreach (PluginRun::waiting($seen->data[$name] ?? null) as $v) {
                $notes[] = "A run saw version {$v['version']} on " . date('j F Y', $v['seen']) . ' and did not install it';
            }
            $rows[] = ['name' => $name, 'state' => '', 'detail' => '', 'can' => $can, 'notes' => $notes];
        }
        return new self('Plugins', $settings, $rows);
    }

    /** The list under its title and count, or why there is no list */
    public function html(): string
    {
        [$icon, $in, $one] = self::WORDS[$this->title];
        $title = '<section class="aung-choices"><h3><span>' . Page::icon($icon) . "$this->title</span>";
        if ($this->rows === null) {
            // With no list to switch, a save sends each saved name back as it is
            $kept = '';
            foreach ($this->settings['selected'] as $name) $kept .= '<input type="hidden" name="selected" value="' . Page::esc($name) . '">';
            return "$title</h3> <p class=\"aung-problem\">$this->problem</p>$kept</section>";
        }
        $all = $this->settings['mode'] === 'all';
        $items = implode('', array_map(fn(array $row): string => $this->row($row, $all), $this->rows));
        [$every, $of] = ["All $this->can that can be updated", " of $this->here selected"];
        // settings.js keeps the count in step from the two texts. The class lock keeps Unraid's own script off the filter
        $title .= " <span class=\"aung-count\" role=\"status\" data-all=\"$every\" data-of=\"$of\">" . ($all ? $every : $this->on . $of) . '</span></h3>';
        if ($this->rows) $title .= '<div class="aung-find">' . Page::icon('search') . "<input type=\"text\" class=\"aung-filter lock\" placeholder=\"Filter by $in\" aria-label=\"Filter by $in\"></div>";
        return "$title<ul>$items</ul><p class=\"aung-none\" hidden>No $one matches that filter.</p></section>";
    }

    /** One row: its switch and initial, then its name, state, detail and notes */
    private function row(array $row, bool $all): string
    {
        $chosen = in_array($row['name'], $this->settings['selected'], true);
        $name = Page::esc($row['name']);
        // A row that cannot be updated keeps a live switch only while it is selected: to take it out
        $switch = ($all ? $row['can'] : $chosen) ? ' checked' : '';
        if ($all || !($row['can'] || $chosen)) $switch .= ' disabled';
        if ($chosen) $switch .= ' data-chosen';
        $out = '<li' . ($row['can'] ? '' : ' class="aung-not"') . "><label><input type=\"checkbox\" role=\"switch\" name=\"selected\" value=\"$name\" aria-label=\"Update $name\"$switch>"
            . '<span class="aung-initial" aria-hidden="true">' . Page::esc(mb_substr($row['name'], 0, 1)) . "</span></label> <div><div><strong>$name</strong>";
        if ($row['state'] !== '') $out .= ' <span class="aung-state">' . (self::STATES[$row['state']] ?? '') . "{$row['state']}</span>";
        $out .= '</div>';
        if ($row['detail'] !== '') $out .= ' <span class="aung-detail">' . Page::esc($row['detail']) . '</span>';
        foreach ($row['notes'] as $note) $out .= ' <span class="aung-note">' . Page::esc($note) . '.</span>';
        return "$out</div></li>";
    }
}
