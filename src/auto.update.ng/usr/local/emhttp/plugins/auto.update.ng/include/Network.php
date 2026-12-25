<?php
namespace AutoUpdateNG;

/** Containers on another container's network (--net=container:X): their place in a run, and their rebuild once X has a new Id. */
final class Network
{
    /** @var array<string, true> the names this run updates */
    private array $queued = [];
    /** @var array<string, string> an owner's old Id => its name, where a container on its network was still to be updated */
    private array $later = [];
    /** @var array<string, true> the containers this run rebuilt or reported */
    private array $done = [];
    /** @var array<string, string> a container still to be updated => its owner, which this run updated and which is gone */
    private array $ownerGone = [];
    /** @var array<string, array{string, string}> an old Id => [its owner, how], where the pass before the after hook left one blocked */
    private array $blockedBefore = [];
    /** @var array<string, true> an old Id => replaced by Unraid's rebuild script, not by its update script */
    private array $ours = [];

    public function __construct(private Docker $docker, private Report $report) {}

    /** Owners before the containers on their network, also through one with no update, else the order given. @param list<array{Name: string, Image: string}> $pending */
    public function order(array $pending): array
    {
        $seen = array_map(fn(array $c) => $this->docker->inspect($c['Name']), $pending);
        $depth = [];
        foreach ($pending as $i => $c) {
            $this->queued[$c['Name']] = true;
            $depth[$i] = 0;
            $at = $seen[$i];
            $been = [];
            // Up the chain, one step for each owner that is pending too; an Id seen before ends a loop
            while ($at !== null && !isset($been[$at['Id']]) && str_starts_with($mode = (string)($at['HostConfig']['NetworkMode'] ?? ''), 'container:')) {
                $been[$at['Id']] = true;
                $j = $this->ownerIn($seen, $mode);
                if ($j !== null) $depth[$i]++;
                $at = $j === null ? $this->docker->inspect(substr($mode, 10)) : $seen[$j];
            }
        }
        $index = array_keys($pending);
        array_multisort($depth, $index, $pending);
        return $pending;
    }

    private function ownerIn(array $seen, string $mode): ?int
    {
        foreach ($seen as $i => $other) {
            if (Docker::onNetworkOf($mode, (string)($other['Id'] ?? ''))) return $i;
        }
        return null;
    }

    /**
     * After the update of $owner, whose Id was $oldId: the containers still on that Id's network are rebuilt or reported,
     * unless Docker gives no answer about $owner. $hookNext: not yet when $owner does not run
     */
    public function after(string $owner, string $oldId, bool $hookNext = false): void
    {
        // Its after hook may start it, and only a running owner's network can be joined
        if ($hookNext && ($this->docker->inspect($owner)['State']['Running'] ?? true) === false) return;
        $this->heal($owner, $oldId, 'updated', true, !$hookNext);
        if ($hookNext) return;
        // Down a chain too: what the pass before the hook left blocked is decided now
        foreach ($this->blockedBefore as $id => [$on, $how]) $this->heal($on, (string)$id, $how, true, true);
        $this->blockedBefore = [];
    }

    /** This run made the container with $oldId again by Unraid's rebuild script, which leaves the containers on its network alone on every version */
    public function rebuilt(string $oldId): void
    {
        $this->ours[$oldId] = true;
    }

    /** The owner of $name's network when this run updated that owner and it is gone, else null */
    public function goneOwner(string $name): ?string
    {
        return $this->ownerGone[$name] ?? null;
    }

    /** After the last update: the containers that were to be updated after their owner and are on its old Id yet */
    public function finish(): void
    {
        foreach ($this->later as $oldId => $owner) $this->heal($owner, (string)$oldId, 'updated', false, true);
    }

    /** $final: the pass after the owner's after hook, or the last one; only it reports what is blocked */
    private function heal(string $owner, string $oldId, string $how, bool $skipQueued, bool $final): void
    {
        // Where webgui has this function, Unraid's own update script rebuilds them (webgui PR #2824)
        if (\function_exists('rebuildNetworkDependents') && !isset($this->ours[$oldId])) return;
        $now = $this->docker->inspect($owner);
        if ($now === null ? !$this->docker->gone($owner) : $now['Id'] === $oldId) return;
        $sharers = $this->docker->sharers($oldId);
        if ($sharers === null) {
            $this->report->add('could not check', "the containers on the network of $owner", "Docker's container list could not be read");
            return;
        }
        $waited = false;
        foreach ($sharers as $s) {
            if (isset($this->done[$s['Name']])) continue;
            if ($skipQueued && isset($this->queued[$s['Name']])) {
                $this->later[$oldId] = $owner;
                // The owner's after hook may bring it back
                if ($now === null) $this->ownerGone[$s['Name']] = $owner;
                else unset($this->ownerGone[$s['Name']]);
                continue;
            }
            $blocked = $this->blocked($s, $owner, $now);
            // The owner's after hook may still resume, start or bring back what blocks it
            if ($blocked !== null && !$final) {
                $this->blockedBefore[$oldId] = [$owner, $how];
                continue;
            }
            $this->done[$s['Name']] = true;
            if ($blocked !== null) {
                $this->report->add('needs attention', $s['Name'], "it uses the network of $owner, which " . ($now === null ? 'is gone' : "this run $how") . $blocked);
                continue;
            }
            if (!$waited) $this->wait($owner);
            $waited = true;
            $this->rebuild($s, $owner, $now['Id'], $how);
            $this->rebuilt($s['Id']);
            $this->heal($s['Name'], $s['Id'], 'rebuilt', $skipQueued, $final);
        }
    }

    /** @return ?string why a container on the network is not rebuilt and what to do, to follow "it uses the network of X, which ..." */
    private function blocked(array $s, string $owner, ?array $now): ?string
    {
        $page = "open the Docker page, where Unraid rebuilds {$s['Name']}";
        if ($now === null) return ": get $owner back first, then $page. A restart is not enough";
        if ($s['Template'] === null) return ', and Unraid has no template to rebuild it from: make it again with the tool that made it';
        if ($s['State'] === 'paused') return ": it is paused, and a rebuild would remove it. Resume it, then $page";
        if (empty($now['State']['Running'])) return " and which does not run: start $owner, then $page";
        // Unraid's rebuild puts the container on the network its template names: checked first, an inspect afterwards is too late
        $net = TemplateNetwork::of($s['Template']);
        $edit = 'it is left as it is. To make it again: Docker page, Edit, check Network Type and Extra Parameters, Apply';
        if ($net === null) return ", but the network option in its template's Extra Parameters cannot be read for sure, so a rebuild could move it: $edit";
        if ($net !== "container:$owner") return ', but its template names the network ' . ($net ?: 'none') . ", not container:$owner, so a rebuild would move it: $edit";
        // Unraid's rebuild runs the template's Repository with its Extra Parameters: a container is rebuilt, never moved to another image
        $moved = match (true) {
            $this->docker->templateImage($s['Template']) !== $s['Image'] => 'the Repository in its template does not name the image it runs on this server',
            $this->docker->templatePulls($s['Template']) => 'its Extra Parameters ask Docker to pull the image on every run',
            default => null,
        };
        return $moved === null ? null : ", but a rebuild could change its image ($moved), so it is left as it is. To rebuild it: $page";
    }

    /** Unraid's own wait after it autostarts the owner, so what starts next finds the owner ready */
    private function wait(string $owner): void
    {
        $seconds = $this->docker->autostartWait($owner);
        if ($seconds < 1) return;
        $this->report->log("waiting $seconds seconds for $owner, its autostart wait on the Docker page");
        sleep($seconds);
    }

    /** Unraid's rebuild script tells nothing: Docker's state does. The container ends as it was, running or stopped, unless it is off the owner's network */
    private function rebuild(array $s, string $owner, string $ownerId, string $how): void
    {
        $name = $s['Name'];
        // Docker keeps restarting one its restart policy wants running, here one whose network went away
        $verb = in_array($s['State'], ['running', 'restarting'], true) ? 'start' : 'stop';
        $this->docker->rebuild($name);
        $after = $this->docker->inspect($name);
        if ($after === null && !$this->docker->gone($name)) {
            $this->report->add('could not check', $name, 'Docker did not answer after its rebuild');
        } elseif ($after === null) {
            $back = 'To get it back: Docker page, Add Container, pick its template';
            $this->report->add('needs attention', $name, "it is gone: Unraid removed it to rebuild it on the network of $owner and could not make it again. $back");
        } elseif (!Docker::onNetworkOf((string)($after['HostConfig']['NetworkMode'] ?? ''), $ownerId)) {
            // Off the owner's network it would run outside what that network is for, a VPN for example
            $refused = $this->docker->setRunning($name, false, !empty($after['State']['Running']));
            $off = "its rebuild did not put it on the network of $owner";
            $check = 'check Network Type and Extra Parameters in its template';
            $this->report->add('needs attention', $name, $refused === null ? "$off, so it was stopped: $check"
                : "$off, and it did not stop: stop it on the Docker page and $check", (string)$refused);
        } elseif (($refused = $this->docker->setRunning($name, $verb === 'start', !empty($after['State']['Running']))) !== null) {
            $this->report->add('needs attention', $name, "it was rebuilt on the network of $owner, but it did not $verb: $verb it on the Docker page", $refused);
        } else {
            $this->report->log("$name: rebuilt: uses the network of $owner, which this run $how");
        }
    }
}
