<?php
namespace AutoUpdateNG;

/** One Docker update run: candidates from Docker's live list, one pull per tag, then one update at a time, judged by Docker's Ids. */
final class DockerRun
{
    /** Seconds a new container must keep running to count as updated */
    private const SETTLE = 10;

    /** @var array<string, string> tag => the digest Docker named when this run pulled it */
    private array $digests = [];

    /** @param array{mode: string, selected: list<string>, notify: bool, check: bool} $settings; $retry: what tries this run's failed pulls again later, null for a run that has no later try */
    public function __construct(private Docker $docker, private Report $report, private Hooks $hooks, private Network $network, private array $settings, private ?Retry $retry) {}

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
        if ($this->settings['check'] && !$this->docker->refreshFlags()) {
            $this->report->add('could not check', "Unraid's update check", 'it ended with an error, so its update flags may be old');
        }
        $containers = $this->docker->containers();
        $candidates = $this->candidates($containers);
        $failed = $this->pull($candidates);
        $waiting = $this->failures($candidates, $failed);
        $pending = $this->pending($candidates, $failed);
        $this->update($pending);
        $this->settleFlags($candidates, $pending, $containers ?? []);
        // A later try that only failed again, with another to come, has nothing new to tell
        $quiet = $this->retry?->later() && $this->report->count() === $waiting;
        $this->report->end($this->settings['notify'] && !$quiet);
    }

    /** @return list<array{Name: string, Image: string, Unknown: bool}> the containers to pull for */
    private function candidates(?array $containers): array
    {
        if ($containers === null) {
            $this->report->add('could not check', 'Docker', 'its container list could not be read');
            return [];
        }
        $all = $this->settings['mode'] === 'all';
        $out = [];
        foreach ($containers as $c) {
            $name = (string)$c['Name'];
            if (!$all && !in_array($name, $this->settings['selected'], true)) continue;
            $why = Docker::notUpdatable($c);
            if ($why !== null) {
                // Under "all" this is every Compose container, every night: say it only for one the user chose
                if (!$all) $this->report->log("$name: skipped, $why");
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
            $error = $this->docker->pull($tag, $digest);
            if ($error !== null) $failed[$tag] = $error;
            elseif ($digest !== null) $this->digests[$tag] = $digest;
        }
        return $failed;
    }

    /** Reports each candidate whose pull failed, once a later try is left for them when this run has one. @return int how many a later try pulls for again */
    private function failures(array $candidates, array $failed): int
    {
        $left = array_filter($candidates, fn(array $c) => isset($failed[$c['Image']]));
        $next = $this->retry?->start(array_column($left, 'Name'));
        $reason = 'pull failed' . ($next === null ? '' : Report::NEXT_TRY . date('H:i', $next));
        foreach ($left as $c) $this->report->add($c['Unknown'] ? 'could not check' : 'not updated', $c['Name'], $reason, $failed[$c['Image']]);
        return $next === null ? 0 : count($left);
    }

    /** @return list<array{Name: string, Image: string}> the candidates whose pull worked and that still do not run their tag's image */
    private function pending(array $candidates, array $failed): array
    {
        $out = [];
        foreach ($candidates as $c) {
            if (isset($failed[$c['Image']])) continue;
            if ($this->onItsTag($c['Name'], $c['Image'])) {
                $this->report->log("{$c['Name']}: already runs the newest image");
            } else {
                $out[] = $c;
            }
        }
        return $out;
    }

    /** Unraid's flag stays on update after a pull of ours (for good up to 7.4.1, webgui #2710): record each tag on which no candidate needed an update and every container runs the pulled image, unless a flag is unknown, then check again */
    private function settleFlags(array $candidates, array $pending, array $containers): void
    {
        $behind = array_column($pending, 'Image');
        $set = [];
        foreach ($this->digests as $tag => $digest) {
            $unknown = array_column(array_filter($candidates, fn(array $c) => $c['Image'] === $tag), 'Unknown');
            // Unraid's check got no digest for an unknown flag, and its next check can undo the record
            if (in_array($tag, $behind, true) || in_array(true, $unknown, true)) continue;
            // Unraid keeps one flag per tag: a container on it still on an older image, selected or not, keeps it on update
            $names = array_column(array_filter($containers, fn(array $c) => $c['Image'] === $tag), 'Name');
            if (array_filter($names, fn(string $name) => !$this->onItsTag($name, $tag))) continue;
            if (!$this->docker->record($tag, $digest)) {
                $this->report->add('could not check', $tag, "Unraid's update flag could not be set, so its Docker page may still show an update");
                continue;
            }
            $this->report->log("$tag: Unraid's update flag set to up to date");
            array_push($set, ...$names);
        }
        // The Docker page shows Unraid's cached flags, which its check reads again
        if ($set && !$this->docker->refreshFlags()) {
            $this->report->add('could not check', "Unraid's update check", 'it ended with an error, so its Docker page may still show an update for ' . implode(', ', $set));
        }
    }

    /** One container at a time, so each is down only for its own update; then the images they left are removed */
    private function update(array $pending): void
    {
        if (!$pending) return;
        $go = $this->hooks->run('before-all');
        $left = [];
        foreach ($this->network->order($pending) as $c) {
            if ($go) $left[] = $this->updateOne($c['Name'], $c['Image']);
            else $this->report->add('not updated', $c['Name'], 'the before-all hook failed');
        }
        $this->network->finish();
        if (!$this->hooks->run('after-all')) $this->report->add('needs attention', 'after-all hook', 'it failed');
        foreach (array_unique(array_filter($left)) as $image) {
            $this->report->log('old image ' . substr($image, 7, 12) . ': ' . ($this->docker->removeUnused($image) ?? 'removed'));
        }
    }

    /** @return ?string the image the container ran before, when it now runs another */
    private function updateOne(string $name, string $tag): ?string
    {
        // Unraid's update would remove it and could not make it again on that network: finish() reports it
        if (($owner = $this->network->goneOwner($name)) !== null) {
            $this->report->log("$name: skipped, it uses the network of $owner, which is gone");
            return null;
        }
        $before = $this->docker->inspect($name);
        if ($before === null) {
            if ($this->docker->gone($name)) $this->report->log("$name: skipped, it no longer exists");
            else $this->report->add('could not check', $name, 'Docker did not answer about it before its update');
            return null;
        }
        // Unraid's script would stop it and start it again, running
        if (!empty($before['State']['Paused'])) {
            $this->report->add('not updated', $name, 'it is paused: resume it and the next run updates it');
            return null;
        }
        if (!$this->hooks->run('before', $name)) {
            $this->report->add('not updated', $name, 'its before hook failed');
            return null;
        }
        $this->report->log("$name: updating");
        $this->docker->update($name);
        // Before the after hook, which may start a container on this one's network. Again after it, which may start this one
        $this->network->after($name, $before['Id'], true);
        if (!$this->hooks->run('after', $name)) $this->report->add('needs attention', "after hook $name", 'it failed');
        $this->network->after($name, $before['Id']);
        // The report goes out at the end of the run: the result is what the after hook left
        $after = $this->settled($name, $before);
        $this->report->add(...$this->judge($name, $tag, $before, $after));
        return $after !== null && $after['Image'] !== $before['Image'] ? $before['Image'] : null;
    }

    /** Docker's view after the update; a new container that runs is read again once it had time to fail: Unraid's script returns as Docker starts it */
    private function settled(string $name, array $before): ?array
    {
        $after = $this->docker->inspect($name);
        if ($after === null || $after['Id'] === $before['Id'] || !self::runs($after, $before)) return $after;
        sleep(self::SETTLE);
        return $this->docker->inspect($name);
    }

    /** Docker reads a container its restart policy keeps bringing back as running: a new container that was restarted does not run */
    private static function runs(array $after, array $before): bool
    {
        return !empty($after['State']['Running']) && ($after['Id'] === $before['Id'] || empty($after['RestartCount']));
    }

    /** @return array{string, string, string} outcome, name and reason of one update. Unraid's script tells nothing: Docker's state does. */
    private function judge(string $name, string $tag, array $before, ?array $after): array
    {
        if ($after === null && !$this->docker->gone($name)) return ['could not check', $name, 'Docker did not answer after its update'];
        if ($after === null) {
            return ['needs attention', $name, 'it is gone: Unraid removed it for the update and could not make it again. To get it back: Docker page, Add Container, pick its template'];
        }
        // Before the Id check: a removal that fails after the stop leaves the old container stopped
        if (!empty($before['State']['Running']) && !self::runs($after, $before)) {
            return ['needs attention', $name, 'it ran before the update and does not run now: start it on the Docker page'];
        }
        if ($after['Id'] === $before['Id']) return ['not updated', $name, "Unraid's update script left it as it was"];
        $newest = $this->docker->imageOf($tag);
        if ($newest === null) return ['could not check', $name, "Docker did not show the image of $tag after its update"];
        if ($after['Image'] !== $newest) return ['not updated', $name, "Unraid made it again, but not on the image of $tag: check the Repository in its template"];
        return ['updated', $name, ''];
    }
}
