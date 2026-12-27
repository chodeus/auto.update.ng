<?php
namespace AutoUpdateNG;

/** Which policy each container has: the one chosen for its name, else the default. All and Selected are policies too, the built-in ones with no wait: every container is Automatic, or the selected ones are and the rest are Off. */
final class Policies
{
    public const DAY = 86400;
    /** @var array<string, array{id: string, name: string, action: string, days: int}> */
    private array $byId;

    /** @param array{mode: string, selected: list<string>, policies: list<array>, default: string, assigned: array<string, string>} $settings the docker settings */
    public function __construct(private array $settings)
    {
        if ($settings['mode'] !== 'policies') {
            $all = $settings['mode'] === 'all';
            $this->settings = $settings = ['policies' => Settings::DEFAULTS['docker']['policies'], 'default' => $all ? 'auto' : 'off', 'assigned' => $all ? [] : array_fill_keys($settings['selected'], 'auto')];
        }
        $this->byId = array_column($settings['policies'], null, 'id');
    }

    /** The policy of a container; null when the one chosen for it is not in the list: a run must then leave the container alone */
    public function of(string $name): ?array
    {
        return $this->byId[$this->settings['assigned'][$name] ?? $this->settings['default']] ?? null;
    }

    /** Whether the user chose this name, rather than leaving it to the default */
    public function chosen(string $name): bool
    {
        return isset($this->settings['assigned'][$name]);
    }

    /** False when every container has a policy that does nothing */
    public function any(): bool
    {
        return (bool)array_filter($this->used(), fn(?array $policy) => $policy === null || $policy['action'] !== 'never');
    }

    /** True when a policy in use has days to wait */
    public function wait(): bool
    {
        return (bool)array_filter($this->used(), fn(?array $policy) => $policy !== null && $policy['action'] !== 'never' && $policy['days'] > 0);
    }

    /** True for a policy that needs the time each version was first seen: one that waits or that only notifies */
    public static function timed(array $policy): bool
    {
        return $policy['action'] === 'notify' || ($policy['action'] === 'auto' && $policy['days'] > 0);
    }

    /** @return list<?array> the default policy and each one chosen for a container, null for one that is not in the list */
    private function used(): array
    {
        return array_map(fn(string $id) => $this->byId[$id] ?? null, array_values(array_unique([$this->settings['default'], ...array_values($this->settings['assigned'])])));
    }
}
