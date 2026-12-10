<?php
namespace AutoUpdateNG;

/** One Docker update run: candidates from Docker's live list, one pull per tag, then Docker's image Ids decide. */
final class DockerRun
{
    /** @param array{mode: string, selected: list<string>, notify: bool} $settings */
    public function __construct(private Docker $docker, private Report $report, private array $settings) {}

    public function run(): void
    {
        if (!$this->docker->running()) {
            $this->report->log('Docker is not running: nothing was checked');
            return;
        }
        if ($this->settings['mode'] !== 'all' && !$this->settings['selected']) {
            $this->report->log('No container is selected: nothing was checked');
            return;
        }
        if (!$this->docker->refreshFlags()) {
            $this->report->add('could not check', "Unraid's update check", 'it ended with an error, so its update flags may be old');
        }
        $candidates = $this->candidates();
        $failed = $this->pull($candidates);
        foreach ($this->pending($candidates, $failed) as $name) $this->report->log("$name: update pending");
        $this->report->send($this->settings['notify']);
    }

    /** @return list<array{Name: string, Image: string, Unknown: bool}> the containers to pull for */
    private function candidates(): array
    {
        $containers = $this->docker->containers();
        if ($containers === null) {
            $this->report->add('could not check', 'Docker', 'its container list could not be read');
            return [];
        }
        $all = $this->settings['mode'] === 'all';
        $out = [];
        foreach ($containers as $c) {
            $name = (string)$c['Name'];
            if (!$all && !in_array($name, $this->settings['selected'], true)) continue;
            if ($c['Manager'] !== 'dockerman' || !$c['Template']) {
                // Under "all" this is every Compose container, every night: say it only for one the user chose
                if (!$all) $this->report->log("$name: skipped, " . ($c['Manager'] === 'dockerman' ? 'Unraid has no template for it' : "Unraid's Docker manager did not make it"));
                continue;
            }
            // Unraid's flag only says where to look: 'true' is up to date, 'false' an update, anything else unknown
            if ($c['Updated'] === 'true' && $this->onItsTag($name, $c['Image'])) continue;
            $out[] = ['Name' => $name, 'Image' => $c['Image'], 'Unknown' => !in_array($c['Updated'], ['true', 'false'], true)];
        }
        return $out;
    }

    private function onItsTag(string $name, string $tag): bool
    {
        $image = $this->docker->inspect($name)['Image'] ?? null;
        return $image !== null && $image === $this->docker->imageOf($tag);
    }

    /** Pulls each candidate's tag once. @return array<string, string> tag => Docker's message, for each pull that failed */
    private function pull(array $candidates): array
    {
        $failed = [];
        foreach (array_unique(array_column($candidates, 'Image')) as $tag) {
            $this->report->log("pulling $tag");
            $error = $this->docker->pull($tag);
            if ($error !== null) $failed[$tag] = $error;
        }
        return $failed;
    }

    /** @return list<string> the candidates whose pull worked and that still do not run their tag's image */
    private function pending(array $candidates, array $failed): array
    {
        $out = [];
        foreach ($candidates as $c) {
            if (isset($failed[$c['Image']])) {
                $this->report->add($c['Unknown'] ? 'could not check' : 'not updated', $c['Name'], "pull failed: {$failed[$c['Image']]}");
            } elseif ($this->docker->inspect($c['Name']) === null) {
                if ($this->docker->gone($c['Name'])) $this->report->log("{$c['Name']}: skipped, it no longer exists");
                else $this->report->add('could not check', $c['Name'], 'Docker did not answer about it after the pull');
            } elseif ($this->onItsTag($c['Name'], $c['Image'])) {
                $this->report->log("{$c['Name']}: already runs the newest image");
            } else {
                $out[] = $c['Name'];
            }
        }
        return $out;
    }
}
