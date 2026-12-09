<?php
namespace AutoUpdateNG;

/** The only file that talks to Docker or runs Unraid's Docker scripts. Unraid's DockerClient.php must be loaded first. */
final class Docker
{
    private const SCRIPTS = '/usr/local/emhttp/plugins/dynamix.docker.manager/scripts';

    public function __construct(private \DockerClient $client, private \DockerTemplates $templates) {}

    /** Unraid's own test: dockerd's pid file names a live process */
    public function running(): bool
    {
        $pid = trim((string)@file_get_contents('/var/run/dockerd.pid'));
        return ctype_digit($pid) && is_dir("/proc/$pid");
    }

    /** Has Unraid check every image again. Its script counts the processes named docker: run it as itself, never through php. */
    public function refreshFlags(): bool
    {
        exec(escapeshellarg(self::SCRIPTS . '/dockerupdate') . ' check nonotify 2>&1', $said, $status);
        return $status === 0;
    }

    /** Docker's live containers as Unraid lists them, each with Unraid's Template path and Updated flag; null when the list cannot be read */
    public function containers(): ?array
    {
        $this->client->flushCaches();
        // getDockerContainers() reads a failed request as an empty list: ask once for the answer's status
        $this->client->getDockerJSON('/containers/json?all=1', 'GET', $code);
        if ($code !== true) return null;
        $info = $this->templates->getAllInfo();
        return array_map(
            fn(array $c) => $c + ['Template' => $info[$c['Name']]['template'] ?? null, 'Updated' => $info[$c['Name']]['updated'] ?? null],
            array_values($this->client->getDockerContainers())
        );
    }

    /** Docker's own inspect of a container, or null when Docker has none by that name or cannot be asked */
    public function inspect(string $name): ?array
    {
        $data = $this->client->getDockerJSON('/containers/' . rawurlencode($name) . '/json', 'GET', $code);
        return $code === true && is_string($data['Id'] ?? null) && is_string($data['Image'] ?? null) ? $data : null;
    }

    /** True when Docker answers that it has no container by that name */
    public function gone(string $name): bool
    {
        $said = $this->client->getDockerJSON('/containers/' . rawurlencode($name) . '/json', 'GET', $code);
        return $code !== true && str_starts_with((string)($said['message'] ?? ''), 'No such container');
    }

    /** The full Id of the image a tag or other reference points to on this server, or null */
    public function imageOf(string $reference): ?string
    {
        if (!preg_match('#^[A-Za-z0-9._:/@-]+$#', $reference)) return null;
        $data = $this->client->getDockerJSON("/images/$reference/json", 'GET', $code);
        return $code === true && is_string($data['Id'] ?? null) ? $data['Id'] : null;
    }

    /** Pulls a tag through Unraid's client. Null when Docker then has the tag's image, else why not. */
    public function pull(string $tag): ?string
    {
        $error = null;
        $ended = false;
        $this->client->pullImage($tag, function ($line) use (&$error, &$ended) {
            $said = json_decode((string)$line, true);
            if (!is_array($said)) return;
            // Docker refuses a pull with "message" before the stream starts and with "error" inside it
            foreach (['error', 'message'] as $key) {
                if (is_string($said[$key] ?? null) && $said[$key] !== '') $error ??= $said[$key];
            }
            if (is_string($said['status'] ?? null) && str_starts_with($said['status'], 'Status: ')) $ended = true;
        });
        if ($error === null && !$ended) return 'Docker ended the pull without a result';
        if ($error === null && $this->imageOf($tag) === null) return 'Docker has no image for the tag after the pull';
        return $error;
    }
}
