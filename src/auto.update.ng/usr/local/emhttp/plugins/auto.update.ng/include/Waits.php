<?php
namespace AutoUpdateNG;

/** The containers whose policy waits or only notifies: each version is timed from the check that first saw it, and one that has waited is told, or pulled for the run to install. */
final class Waits
{
    private Versions $versions;
    private bool $unreadable;
    /** @var array<string, list<string>> image Id => its digests */
    private array $digests = [];
    /** @var array<string, string|array{string}> a version as name@digest => the Id of its pulled image, or [why it was not pulled] */
    private array $pulled = [];
    /** @var array<string, string> tag => the registry's version of it, where a container already runs its image under another digest */
    public array $same = [];
    private bool $told = false;

    public function __construct(private Docker $docker, private Report $report, private Policies $policies)
    {
        $state = new State(Versions::FILE);
        $this->unreadable = $state->unreadable;
        $this->versions = new Versions($state);
    }

    /** Times what Unraid's check just found, and nothing else. @return array<string, string> tag => the digest the registry has now */
    public function look(array $containers): array
    {
        $now = time();
        $images = $partly = $onTag = $offered = [];
        foreach ($this->timed($containers) as $c) {
            $onTag[$c['Image']][] = $c['Name'];
            $image = $this->docker->inspect($c['Name'])['Image'] ?? null;
            $digests = $image === null ? null : $this->digestsOf($image);
            if ($digests !== null) $images[$c['Image']][$image] = $digests;
            else $partly[$c['Image']] = true;
        }
        foreach ($onTag as $tag => $names) {
            $digest = $this->docker->offered($tag);
            if ($digest === null) continue;
            $offered[$tag] = $digest;
            $this->versions->see($tag, $digest, $images[$tag] ?? [], !isset($partly[$tag]), $now);
        }
        $this->save($onTag, $now);
        return $offered;
    }

    /** After look(): tells what a policy only notifies of, and pulls what has waited. @param array<string, string> $offered look()'s answer @return list<array{Name: string, Image: string, Digest: string, Wanted: string, Older: bool, Template: string}> what to update */
    public function due(array $containers, array $offered): array
    {
        if ($this->unreadable) $this->report->log(Versions::FILE . ' could not be read: every wait for a container update starts again');
        $now = time();
        $out = $onTag = [];
        foreach ($this->timed($containers) as $c) {
            $onTag[$c['Image']][] = $c['Name'];
            if (!isset($offered[$c['Image']])) {
                $this->report->add('could not check', $c['Name'], "Unraid's update check got no answer for {$c['Image']}");
                continue;
            }
            $image = $this->docker->inspect($c['Name'])['Image'] ?? null;
            $digests = $image === null ? null : $this->digestsOf($image);
            if ($digests === null) {
                $this->report->add('could not check', $c['Name'], 'Docker did not answer about its image');
                continue;
            }
            $newer = $this->versions->newer($c['Image'], $image, $digests);
            if ($newer && ($found = $this->decide($c, $image, $newer, $offered[$c['Image']], $now)) !== null) $out[] = $found;
        }
        $this->save($onTag, $now);
        return $out;
    }

    /** What to install for one container with newer versions, or null */
    private function decide(array $c, string $image, array $newer, string $offered, int $now): ?array
    {
        [$name, $tag, $policy] = [$c['Name'], $c['Image'], $this->policies->of($c['Name'])];
        $days = $policy['days'];
        $waited = Versions::waited($newer, $days, $now);
        if ($policy['action'] === 'notify') {
            // Once for each version, not on every run
            if ($waited && $this->versions->tell($tag, $name, $waited[0]['digest'])) $this->report->add('update ready', $name, 'version ' . Versions::short($waited[0]['digest']));
            return null;
        }
        $only = $this->docker->onlyNewest($c);
        if ($only !== null) $waited = array_filter($waited, fn(array $v) => $v['digest'] === $offered);
        foreach ($waited as $v) {
            $version = 'version ' . Versions::short($v['digest']);
            $wanted = $this->pull($tag, $v['digest']);
            if (is_string($wanted)) {
                if ($wanted === $image) {
                    $this->report->log("$name: already runs the image of $version");
                    if ($v['digest'] === $offered) $this->same[$tag] = $offered;
                    return null;
                }
                $this->report->log("$name: $version has waited " . self::days($now - $v['at']) . " of $days");
                return ['Name' => $name, 'Image' => $tag, 'Digest' => $v['digest'], 'Wanted' => $wanted, 'Older' => $v['digest'] !== $offered, 'Template' => $c['Template']];
            }
            // An older one that has waited may still be there
            if ($v['digest'] !== $offered && preg_match('/manifest unknown|not found/i', $wanted[0])) {
                $this->report->log("$name: $version is no longer in the registry: {$wanted[0]}");
                $this->versions->forget($tag, $v['digest']);
                $newer = array_values(array_filter($newer, fn(array $n) => $n !== $v));
                continue;
            }
            $this->report->add('not updated', $name, "pull of $version failed", $wanted[0]);
            return null;
        }
        $this->report->log("$name: waiting: version " . Versions::short($newer[0]['digest']) . ' has waited ' . self::days($now - $newer[0]['at']) . " of $days");
        $since = $now - $newer[0]['at'];
        // A tag that moves more often than the wait never gets its newest version to the end of it
        if ($only !== null && $since > 2 * $days * Policies::DAY && $this->versions->tell($tag, $name, $image)) {
            $this->report->add('not updated', $name, 'its updates have waited ' . self::days($since) . ": it can take only the newest version ($only), and a newer one came out before each wait ended. Give it a policy with a shorter wait, or use Update now");
        }
        return null;
    }

    /** Pulls one version by its digest, once a run. @return string|array{string} the Id of its image, or [why not] */
    private function pull(string $tag, string $digest): string|array
    {
        $reference = self::reference($tag, $digest);
        if (!isset($this->pulled[$reference])) {
            $this->report->log("pulling $reference");
            $error = $this->docker->pull($reference);
            $this->pulled[$reference] = $error === null ? ($this->docker->imageOf($reference) ?? ['Docker has no image for it after the pull']) : [$error];
        }
        return $this->pulled[$reference];
    }

    /** name:tag and a digest as name@digest */
    private static function reference(string $tag, string $digest): string
    {
        return preg_replace('#:[^:/]+$#', '', $tag) . "@$digest";
    }

    /** True when the image a tag had is a newer version than $digest and a container other than $name still runs it: the tag then goes back to it */
    public function keepsTag(string $tag, string $had, string $digest, string $name, array $containers): bool
    {
        $others = array_filter($containers, fn(array $c) => $c['Image'] === $tag && $c['Name'] !== $name && ($this->docker->inspect($c['Name'])['Image'] ?? null) === $had);
        if (!$others) return false;
        $after = array_column($this->versions->newer($tag, '', [$digest]), 'digest');
        return (bool)array_intersect($after, $this->digestsOf($had) ?? []);
    }

    /** @return list<array> the containers a run can update whose policy needs the times */
    private function timed(array $containers): array
    {
        return array_values(array_filter($containers, function (array $c) {
            $policy = $this->policies->of((string)$c['Name']);
            return $policy !== null && Policies::timed($policy) && Docker::notUpdatable($c) === null;
        }));
    }

    private function digestsOf(string $image): ?array
    {
        return $this->digests[$image] ??= $this->docker->digestsOf($image);
    }

    private function save(array $onTag, int $now): void
    {
        if ($this->versions->save($onTag, $now) || $this->told) return;
        $this->told = true;
        $this->report->add('needs attention', 'Auto Update NG', Versions::FILE . " cannot be written, so a container update's wait may start again on every run: check the flash drive");
    }

    private static function days(int $seconds): string
    {
        $days = intdiv($seconds, Policies::DAY);
        return $days === 1 ? '1 day' : "$days days";
    }
}
