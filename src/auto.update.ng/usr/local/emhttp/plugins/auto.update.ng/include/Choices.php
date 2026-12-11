<?php
namespace AutoUpdateNG;

/** The containers or plugins a tab of the settings page lists, each with its switch. Every name and note is escaped here. */
final class Choices
{
    // For each list: what its filter looks in, and what it calls one row
    private const FILTER = ['Containers' => ['name or image', 'container'], 'Plugins' => ['name', 'plugin']];

    /** @param ?list<array{name: string, state: string, detail: string, can: bool, notes: list<string>}> $rows null with $problem: there is no list */
    private function __construct(private string $title, private array $settings, private ?array $rows, private string $problem = '') {}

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
            $state = $c['Paused'] ? 'Paused' : ($c['Running'] ? 'Running' : 'Stopped');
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

    /** The list under its title and count, or why there is no list. A selected name the server does not have gets a row too */
    public function html(): string
    {
        $title = "<div class=\"aung-choices\"><p><strong>$this->title</strong> ";
        if ($this->rows === null) {
            // With no list to switch, a save sends each saved name back as it is
            $kept = '';
            foreach ($this->settings['selected'] as $name) $kept .= '<input type="hidden" name="selected" value="' . Page::esc($name) . '">';
            return "$title<span class=\"orange-text\">$this->problem</span></p>$kept</div>";
        }
        $all = $this->settings['mode'] === 'all';
        $rows = $this->rows;
        foreach (array_diff($this->settings['selected'], array_column($rows, 'name')) as $name) {
            $rows[] = ['name' => $name, 'state' => 'Missing', 'detail' => '', 'can' => false, 'notes' => ['Not on this server now: your choice is kept']];
        }
        $can = $on = 0;
        $items = '';
        foreach ($rows as $row) {
            $chosen = in_array($row['name'], $this->settings['selected'], true);
            $can += (int)$row['can'];
            $on += (int)($row['can'] && $chosen);
            $name = Page::esc($row['name']);
            // A row that cannot be updated keeps a live switch only while it is selected: to take it out
            $switch = ($all ? $row['can'] : $chosen) ? ' checked' : '';
            if ($all || !($row['can'] || $chosen)) $switch .= ' disabled';
            if ($chosen) $switch .= ' data-chosen';
            $items .= '<li' . ($row['can'] ? '' : ' class="aung-not"') . "><label><input type=\"checkbox\" role=\"switch\" name=\"selected\" value=\"$name\"$switch> $name</label>";
            foreach (['state', 'detail'] as $part) {
                if ($row[$part] !== '') $items .= " <span class=\"aung-$part\">" . Page::esc($row[$part]) . '</span>';
            }
            foreach ($row['notes'] as $note) $items .= ' <span class="aung-note">' . Page::esc($note) . '.</span>';
            $items .= '</li>';
        }
        [$every, $of] = ["All $can that can be updated", " of $can selected"];
        [$in, $one] = self::FILTER[$this->title];
        // settings.js keeps the count in step from the two texts. The class lock keeps Unraid's own script off the filter
        $title .= "<span class=\"aung-count\" data-all=\"$every\" data-of=\"$of\">" . ($all ? $every : $on . $of) . '</span>';
        if ($rows) $title .= " <input type=\"text\" class=\"aung-filter lock\" placeholder=\"Filter by $in\" aria-label=\"Filter by $in\">";
        return "$title</p><ul>$items</ul><div class=\"aung-none\" hidden>No $one matches that filter.</div></div>";
    }
}
