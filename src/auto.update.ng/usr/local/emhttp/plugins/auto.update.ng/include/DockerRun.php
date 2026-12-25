<?php
namespace AutoUpdateNG;

/** One Docker update run: candidates from Docker's live list, one pull per tag, then one update at a time, judged by Docker's Ids. What a policy lets wait comes from Waits, by digest. */
final class DockerRun
{
    /** Seconds a new container must keep running to count as updated */
    private const SETTLE = 10;

    /** @var array<string, string> tag => the digest Docker named when this run pulled it */
    private array $digests = [];
    private Policies $policies;

    /** @param array{mode: string, selected: list<string>, policies: list<array>, default: string, assigned: array<string, string>, notify: bool, check: bool} $settings */
    public function __construct(private Docker $docker, private Report $report, private Hooks $hooks, private Network $network, private array $settings)
    {
        $this->policies = new Policies($settings);
    }

    /** Between the runs of a schedule rarer than daily: times the versions that are out, and changes no container */
    public function look(): void
    {
        if (!$this->docker->running() || !$this->docker->refreshFlags()) return;
        $containers = $this->docker->containers();
        if ($containers !== null) (new Waits($this->docker, $this->report, $this->policies))->look($containers);
    }

    public function run(): void
    {
        if (!$this->docker->running()) {
            $this->report->log('Docker is not running: nothing was checked');
            return;
        }
        if (!$this->policies->any()) {
            $this->report->log(($this->settings['mode'] === 'policies' ? 'No container has a policy that updates it' : 'No container is selected') . ': nothing was checked');
            return;
        }
        $checked = $this->settings['check'] && $this->docker->refreshFlags();
        if ($this->settings['check'] && !$checked) {
            $this->report->add('could not check', "Unraid's update check", 'it ended with an error, so its update flags may be old');
        }
        $containers = $this->docker->containers();
        $candidates = $this->candidates($containers);
        $failed = $this->pull($candidates);
        $pending = $this->pending($candidates, $failed);
        // With no fresh check, nothing says that a version is still the publisher's
        $waits = $checked && $containers ? new Waits($this->docker, $this->report, $this->policies) : null;
        $pending = [...$pending, ...($waits?->due($containers, $waits->look($containers)) ?? [])];
        $this->update($pending, $waits, $containers ?? []);
        $this->digests += $waits?->same ?? [];
        $this->settleFlags($candidates, $pending, $containers ?? []);
        $this->report->end($this->settings['notify']);
    }

    /** @return list<array{Name: string, Image: string, Unknown: bool}> the containers to pull for */
    private function candidates(?array $containers): array
    {
        if ($containers === null) {
            $this->report->add('could not check', 'Docker', 'its container list could not be read');
            return [];
        }
        $out = [];
        foreach ($containers as $c) {
            $name = (string)$c['Name'];
            $policy = $this->policies->of($name);
            if ($policy !== null && $policy['action'] === 'never') continue;
            $why = Docker::notUpdatable($c);
            if ($why !== null) {
                // Under All, or the default policy, this is every Compose container, every night: say it only for one the user chose
                if ($this->policies->chosen($name)) $this->report->log("$name: skipped, $why");
                continue;
            }
            if ($policy === null) {
                $this->report->add('not updated', $name, 'its policy is not in the list any more: choose one on the settings page');
                continue;
            }
            if (Policies::timed($policy)) continue;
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

    /** @return list<array{Name: string, Image: string}> the candidates whose pull worked and that still do not run their tag's image */
    private function pending(array $candidates, array $failed): array
    {
        $out = [];
        foreach ($candidates as $c) {
            if (isset($failed[$c['Image']])) {
                $this->report->add($c['Unknown'] ? 'could not check' : 'not updated', $c['Name'], 'pull failed', $failed[$c['Image']]);
            } elseif ($this->onItsTag($c['Name'], $c['Image'])) {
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
    private function update(array $pending, ?Waits $waits, array $containers): void
    {
        if (!$pending) return;
        $go = $this->hooks->run('before-all');
        $left = [];
        foreach ($this->network->order($pending) as $c) {
            if ($go) $left[] = $this->updateOne($c, $waits, $containers);
            else $this->report->add('not updated', $c['Name'], 'the before-all hook failed');
        }
        $this->network->finish();
        if (!$this->hooks->run('after-all')) $this->report->add('needs attention', 'after-all hook', 'it failed');
        foreach (array_unique(array_filter($left)) as $image) {
            $this->report->log('old image ' . substr($image, 7, 12) . ': ' . ($this->docker->removeUnused($image) ?? 'removed'));
        }
    }

    /** @return ?string the image the container ran before, when it now runs another */
    private function updateOne(array $c, ?Waits $waits, array $containers): ?string
    {
        [$name, $tag, $wanted] = [$c['Name'], $c['Image'], $c['Wanted'] ?? null];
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
        $refused = null;
        if ($c['Older'] ?? false) $refused = $this->older($c, $before['Id'], $waits, $containers);
        else $this->docker->update($name);
        // Before the after hook, which may start a container on this one's network. Again after it, which may start this one
        $this->network->after($name, $before['Id'], true);
        if (!$this->hooks->run('after', $name)) $this->report->add('needs attention', "after hook $name", 'it failed');
        $this->network->after($name, $before['Id']);
        // The report goes out at the end of the run: the result is what the after hook left
        $after = $this->settled($name, $before);
        // Unraid's update pulls the tag itself: a version pushed since the check comes with it
        if ($wanted !== null && !$c['Older'] && $after !== null && $after['Image'] !== $before['Image'] && $after['Image'] !== $wanted) {
            $this->report->log("$name: took a version that came out during this run");
            $wanted = null;
        }
        $this->report->add(...($refused !== null && ($after['Id'] ?? null) === $before['Id'] && self::runs($after, $before) ? ['not updated', $name, ...$refused] : $this->judge($name, $tag, $before, $after, $wanted)));
        return $after !== null && $after['Image'] !== $before['Image'] ? $before['Image'] : null;
    }

    /** Installs a version that is no longer the tag's newest: this server's tag is put on its image, and Unraid's rebuild script makes the container, whose Id is $id, again from it. @return ?list<string> why it was not done, and Docker's words */
    private function older(array $c, string $id, Waits $waits, array $containers): ?array
    {
        [$name, $tag] = [$c['Name'], $c['Image']];
        $had = $this->docker->imageOf($tag);
        // Not when the tag has moved on: another pull gave it a version of its own in the meantime
        $back = function () use ($had, $tag, $name, $c): void {
            $now = $had === null ? null : $this->docker->imageOf($tag);
            if ($had === null || ($now !== null && $now !== $c['Wanted'])) return;
            $refused = $now === null ? 'Docker did not answer about it' : $this->docker->tag($had, $tag);
            if ($refused !== null) $this->report->add('needs attention', $name, "$tag names another version on this server now and could not be put back", $refused);
        };
        if (($refused = $this->docker->tag($c['Wanted'], $tag)) !== null) return ['Docker did not put its tag on the version', $refused];
        if ($this->docker->templateImage($c['Template']) !== $c['Wanted']) {
            $back();
            return ["its template does not name $tag"];
        }
        // The before hook may have stopped it. Unraid's rebuild script would kill it, and leaves it stopped when it does not autostart
        $state = $this->docker->inspect($name)['State'] ?? null;
        if ($state === null) {
            $back();
            return ['Docker did not answer about it after its before hook'];
        }
        $runs = !empty($state['Running']);
        if (($refused = $this->docker->setRunning($name, false, $runs)) !== null) {
            $back();
            return ['it did not stop', $refused];
        }
        $this->docker->rebuild($name);
        $this->network->rebuilt($id);
        $refused = $this->docker->setRunning($name, $runs, !empty($this->docker->inspect($name)['State']['Running']));
        if ($refused !== null) $this->report->log("$name: Docker did not " . ($runs ? 'start' : 'stop') . " it after its rebuild: $refused");
        $kept = ($this->docker->inspect($name)['Image'] ?? $c['Wanted']) !== $c['Wanted'];
        if ($kept || ($had !== null && $waits->keepsTag($tag, $had, $c['Digest'], $name, $containers))) $back();
        // Unraid's check then compares the registry with the version that runs
        elseif (!$this->docker->record($tag, $c['Digest']) || !$this->docker->refreshFlags()) $this->report->log("$tag: Unraid's update flag could not be set");
        return null;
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
    private function judge(string $name, string $tag, array $before, ?array $after, ?string $wanted = null): array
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
        $newest = $wanted ?? $this->docker->imageOf($tag);
        if ($newest === null) return ['could not check', $name, "Docker did not show the image of $tag after its update"];
        if ($after['Image'] !== $newest) return ['not updated', $name, "Unraid made it again, but not on the image of $tag: check the Repository in its template"];
        return ['updated', $name, ''];
    }
}
