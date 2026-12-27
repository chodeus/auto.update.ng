<?php
namespace AutoUpdateNG;

/** The versions Unraid's update check found for each tag whose containers wait, each with the run that first saw it. A tag names no date of its own, and a container made again loses nothing: the times are the tag's. */
final class Versions
{
    public const FILE = State::DIR . '/docker-seen.json';
    // A daily run starts some seconds off the one before, and one day a year has 23 hours
    private const SLACK = 7200;
    /** The most versions kept for one tag: the newest one and the oldest ones, which end their wait first */
    private const KEPT = 400;
    /** @var array<string, array{seen: list<array{digest: string, at: int}>, runs: array<string, string>, told: array<string, string>, left?: int}> by tag; runs: image Id => the version it is, or that all newer ones came after ('' for before the first); told: container => what it was last reported for; left: since when no container is on the tag */
    private array $tags = [];

    public function __construct(private State $state)
    {
        $strings = fn(mixed $values) => is_array($values) ? array_filter($values, 'is_string') : [];
        foreach ($state->data as $tag => $record) {
            $seen = is_array($record) && is_array($record['seen'] ?? null) ? $record['seen'] : [];
            $seen = array_values(array_filter($seen, fn($v) => is_array($v) && is_string($v['digest'] ?? null) && is_int($v['at'] ?? null)));
            if (!$seen) continue;
            $this->tags[$tag] = ['seen' => $seen, 'runs' => $strings($record['runs'] ?? null), 'told' => $strings($record['told'] ?? null)]
                + (is_int($record['left'] ?? null) ? ['left' => $record['left']] : []);
        }
    }

    /** The registry has $digest for $tag now. $images: the Id of each image a container on the tag runs => the digests Docker knows it by; $all: false when Docker did not answer about one of them */
    public function see(string $tag, string $digest, array $images, bool $all, int $now): void
    {
        $record = $this->tags[$tag] ?? ['seen' => [], 'runs' => [], 'told' => []];
        // A time ahead of the clock was written while the clock was wrong
        $seen = array_map(fn(array $v) => ['at' => min($v['at'], $now)] + $v, $record['seen']);
        $at = array_search($digest, array_column($seen, 'digest'), true);
        // An older version again: the publisher took back what came after it
        $seen = $at === false ? [...$seen, ['digest' => $digest, 'at' => $now]] : array_slice($seen, 0, $at + 1);
        if (count($seen) > self::KEPT) array_splice($seen, self::KEPT - 1, -1);
        $record = ['seen' => $seen] + $record;
        // Nothing is dropped that the one Docker did not answer about may still wait for
        $runs = $all ? [] : $record['runs'];
        foreach ($images as $id => $digests) $runs[$id] = self::place($record['runs'], $seen, $id, $digests);
        $record['runs'] = $runs;
        // No container goes back to what came before the oldest one still run
        $first = min([count($seen) - 1, ...array_map(fn(string $run) => (int)array_search($run, array_column($seen, 'digest'), true), array_values($runs))]);
        if ($all) $record['seen'] = array_slice($seen, $first);
        $this->tags[$tag] = $record;
    }

    /** The version an image is, or the one that every version it lacks came after: '' when that is all of $seen */
    private static function place(array $runs, array $seen, string $image, array $digests): string
    {
        $listed = array_column($seen, 'digest');
        $own = array_values(array_intersect($listed, $digests));
        if ($own) return end($own);
        if (isset($runs[$image]) && ($runs[$image] === '' || in_array($runs[$image], $listed, true))) return $runs[$image];
        // Not installed by a run and in no list: only what the registry has now is known to be newer
        return $listed[count($listed) - 2] ?? '';
    }

    /** @param list<string> $digests what Docker knows $image by @return list<array{digest: string, at: int}> the versions of $tag newer than that image, oldest first */
    public function newer(string $tag, string $image, array $digests): array
    {
        $record = $this->tags[$tag] ?? null;
        if ($record === null) return [];
        $run = self::place($record['runs'], $record['seen'], $image, $digests);
        $at = array_search($run, array_column($record['seen'], 'digest'), true);
        return array_slice($record['seen'], $at === false ? 0 : $at + 1);
    }

    /** When a version has waited $days */
    public static function due(array $version, int $days): int
    {
        return $days === 0 ? $version['at'] : $version['at'] + $days * Policies::DAY - self::SLACK;
    }

    /** @param list<array{digest: string, at: int}> $newer @return list<array{digest: string, at: int}> those that have waited $days, the newest first */
    public static function waited(array $newer, int $days, int $now): array
    {
        return array_reverse(array_values(array_filter($newer, fn(array $v) => $now >= self::due($v, $days))));
    }

    /** The registry no longer has this version */
    public function forget(string $tag, string $digest): void
    {
        $at = array_search($digest, array_column($this->tags[$tag]['seen'] ?? [], 'digest'), true);
        if ($at === false) return;
        // An image that is this version now counts as the one before it
        $before = $this->tags[$tag]['seen'][$at - 1]['digest'] ?? '';
        $this->tags[$tag]['runs'] = array_map(fn(string $run) => $run === $digest ? $before : $run, $this->tags[$tag]['runs']);
        array_splice($this->tags[$tag]['seen'], $at, 1);
    }

    /** True the first time a container is reported for $what */
    public function tell(string $tag, string $name, string $what): bool
    {
        if (($this->tags[$tag]['told'][$name] ?? null) === $what) return false;
        $this->tags[$tag]['told'][$name] = $what;
        return true;
    }

    /** Saves the times. A tag no container is on ($onTag: tag => its containers' names) keeps them a year. False when the file cannot be written */
    public function save(array $onTag, int $now): bool
    {
        foreach ($this->tags as $tag => &$record) {
            $record['told'] = array_intersect_key($record['told'], array_flip($onTag[$tag] ?? []));
            if (isset($onTag[$tag])) unset($record['left']);
            else $record['left'] = min($record['left'] ?? $now, $now);
        }
        unset($record);
        $this->tags = array_filter($this->tags, fn(array $record) => $record['seen'] && $now - ($record['left'] ?? $now) <= Settings::MAX_DELAY * Policies::DAY);
        ksort($this->tags);
        return $this->state->save($this->tags);
    }

    /** A version as the page, the log and a notification name it: the start of its digest, as Docker shortens an Id */
    public static function short(string $digest): string
    {
        return substr($digest, 7, 12);
    }
}
