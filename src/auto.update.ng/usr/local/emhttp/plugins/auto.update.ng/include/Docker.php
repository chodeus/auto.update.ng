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

    /** Docker's live containers as Unraid lists them, each with Unraid's Template path, Updated flag and Picture (the icon Unraid's Docker page shows: its own Icon is the label); null when the list cannot be read */
    public function containers(): ?array
    {
        $this->client->flushCaches();
        // getDockerContainers() reads a failed request as an empty list: ask once for the answer's status
        $this->client->getDockerJSON('/containers/json?all=1', 'GET', $code);
        if ($code !== true) return null;
        $info = $this->templates->getAllInfo();
        return array_map(
            fn(array $c) => $c + ['Template' => $info[$c['Name']]['template'] ?? null, 'Updated' => $info[$c['Name']]['updated'] ?? null, 'Picture' => (string)($info[$c['Name']]['icon'] ?? '')],
            array_values($this->client->getDockerContainers())
        );
    }

    /** Why a run leaves an entry of containers() alone: Unraid's own update cannot be run for it, or cannot change its image. Null when neither holds */
    public static function notUpdatable(array $c): ?string
    {
        if ($c['Manager'] !== 'dockerman') return "Unraid's Docker manager did not make it";
        if (!$c['Template']) return 'Unraid has no template for it';
        // A digest names one image for good. Unraid lists name:tag@sha256:<hex> as name:<hex>, which is not what the template names
        return str_contains(self::repository($c['Template']), '@') ? 'its Repository pins the image to a digest' : null;
    }

    /** The Repository a template names, '' when the template cannot be read */
    private static function repository(string $template): string
    {
        $xml = @simplexml_load_file($template);
        return $xml === false ? '' : trim((string)$xml->Repository);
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

    /** Runs Unraid's own update script for one container and waits for it. It tells no result up to 7.4.1: judge by inspect(). */
    public function update(string $name): void
    {
        // The script decodes its argument. No pipe is read: see Hooks::run().
        exec(escapeshellarg(self::SCRIPTS . '/update_container') . ' ' . escapeshellarg(rawurlencode($name)) . ' > /dev/null 2>&1');
    }

    /** Removes an image by its full Id, never forced, unless a tag or a container still uses it. @return ?string why it is not removed */
    public function removeUnused(string $id): ?string
    {
        if (!preg_match('/^sha256:[0-9a-f]{64}$/', $id)) return 'kept, its Id cannot be read';
        $image = $this->client->getDockerJSON("/images/$id/json", 'GET', $code);
        if ($code !== true) return str_starts_with((string)($image['message'] ?? ''), 'No such image') ? 'gone already' : 'kept, Docker did not answer about it';
        // Docker's plain removal takes an image's last tag with it: the tag check is ours
        if (!empty($image['RepoTags'])) return 'kept, the tag ' . $image['RepoTags'][0] . ' names it';
        $containers = $this->client->getDockerJSON('/containers/json?all=1', 'GET', $code);
        if ($code !== true) return "kept, Docker's container list could not be read";
        foreach ($containers as $c) {
            if (($c['ImageID'] ?? null) === $id) return 'kept, container ' . ltrim((string)($c['Names'][0] ?? ''), '/') . ' uses it';
        }
        $said = $this->client->getDockerJSON("/images/$id", 'DELETE', $code);
        return $code === true ? null : 'kept, Docker refused: ' . ($said['message'] ?? $code);
    }

    /** True when a raw NetworkMode names the container with that full Id. Docker stores the owner's full Id: compared by prefix. */
    public static function onNetworkOf(string $mode, string $id): bool
    {
        $owner = str_starts_with($mode, 'container:') ? substr($mode, 10) : '';
        return strlen($owner) >= 12 && $id !== '' && (str_starts_with($id, $owner) || str_starts_with($owner, $id));
    }

    /**
     * The containers on the network of the container that has or had this Id; null when Docker's list cannot be read.
     * @return ?list<array{Name: string, Id: string, Image: string, State: string, Template: ?string}>
     */
    public function sharers(string $id): ?array
    {
        $list = $this->client->getDockerJSON('/containers/json?all=1', 'GET', $code);
        if ($code !== true) return null;
        $out = [];
        foreach ($list as $c) {
            if (!self::onNetworkOf((string)($c['HostConfig']['NetworkMode'] ?? ''), $id)) continue;
            $name = ltrim((string)($c['Names'][0] ?? ''), '/');
            // A template belongs to a container only when Unraid's Docker manager made it
            $managed = ($c['Labels']['net.unraid.docker.managed'] ?? '') === 'dockerman';
            $template = $managed ? ($this->templates->getUserTemplate($name) ?: null) : null;
            $out[] = ['Name' => $name, 'Id' => (string)$c['Id'], 'Image' => (string)($c['ImageID'] ?? ''), 'State' => (string)($c['State'] ?? ''), 'Template' => $template];
        }
        return $out;
    }

    /** Runs Unraid's own rebuild script for one container and waits for it. It tells no result: judge by inspect(). */
    public function rebuild(string $name): void
    {
        // Without $var Unraid's script gives the container an empty TZ and HOST_HOSTNAME
        $var = escapeshellarg('auto_prepend_file=' . __DIR__ . '/UnraidVar.php');
        exec("/usr/bin/php -d $var " . escapeshellarg(self::SCRIPTS . '/rebuild_container') . ' ' . escapeshellarg($name) . ' > /dev/null 2>&1');
        // The route for remote WireGuard access, which Unraid's update script gives a container and its rebuild script does not
        \addRoute($name);
    }

    /** Starts or stops a container through Unraid's client when $runs is not what $wanted says. @return ?string Unraid's word for a refusal */
    public function setRunning(string $name, bool $wanted, bool $runs): ?string
    {
        if ($wanted === $runs) return null;
        $code = $wanted ? $this->client->startContainer($name) : $this->client->stopContainer($name);
        return $code === true ? null : (string)$code;
    }

    /** True when a template's Extra Parameters hold --pull=always: Docker then runs the registry's newest image */
    public function templatePulls(string $template): bool
    {
        $xml = @simplexml_load_file($template);
        return $xml !== false && preg_match('/--pull(=|\s+)["\']?always\b/', (string)$xml->ExtraParams) === 1;
    }

    /** The full Id of the image a template's Repository names on this server, or null */
    public function templateImage(string $template): ?string
    {
        return $this->imageOf(self::repository($template));
    }

    /** The seconds Unraid waits after it autostarts this container ("wait" on the Docker page), 0 when it has none */
    public function autostartWait(string $name): int
    {
        foreach (@file('/var/lib/docker/unraid-autostart', FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [] as $row) {
            [$listed, $wait] = array_pad(preg_split('/\s+/', trim($row)) ?: [], 2, '');
            if ($listed === $name) return ctype_digit($wait) ? (int)$wait : 0;
        }
        return 0;
    }

    /** The full Id of the image a tag or other reference points to on this server, or null */
    public function imageOf(string $reference): ?string
    {
        if (!preg_match('#^[A-Za-z0-9._:/@-]+$#', $reference)) return null;
        $data = $this->client->getDockerJSON("/images/$reference/json", 'GET', $code);
        return $code === true && is_string($data['Id'] ?? null) ? $data['Id'] : null;
    }

    /** @return ?list<string> the registry digests Docker knows an image by; null when it does not answer about the image */
    public function digestsOf(string $id): ?array
    {
        $data = preg_match('/^sha256:[0-9a-f]{64}$/D', $id) ? $this->client->getDockerJSON("/images/$id/json", 'GET', $code) : [];
        if (($code ?? null) !== true) return null;
        return array_map(fn(string $name) => substr((string)strrchr($name, '@'), 1), array_values(array_filter((array)($data['RepoDigests'] ?? []), 'is_string')));
    }

    /** The digest the registry has for a tag, as Unraid's last update check kept it; null when it got no answer */
    public function offered(string $tag): ?string
    {
        $status = \DockerUtil::loadJSON($GLOBALS['dockerManPaths']['update-status']);
        $digest = $status[\DockerUtil::ensureImageTag($tag)]['remote'] ?? null;
        return is_string($digest) && preg_match('/^sha256:[0-9a-f]{64}$/D', $digest) ? $digest : null;
    }

    /** Names an image on this server as name:tag, which its last holder loses. @return ?string Docker's word for a refusal */
    public function tag(string $id, string $name): ?string
    {
        $at = (int)strrpos($name, ':');
        $said = $this->client->getDockerJSON("/images/$id/tag?repo=" . rawurlencode(substr($name, 0, $at)) . '&tag=' . rawurlencode(substr($name, $at + 1)), 'POST', $code);
        return $code === true ? null : (string)($said['message'] ?? $code);
    }

    /** Why a container can take only the version the registry has now, and none before it; null when it can take any: Unraid's rebuild script makes it again from the image on this server */
    public function onlyNewest(array $c): ?string
    {
        $xml = @simplexml_load_file((string)$c['Template']);
        return match (true) {
            $xml === false => 'its template cannot be read',
            $this->templatePulls($c['Template']) => '--pull=always in its Extra Parameters',
            // Only Unraid's update script does these for the new container
            trim((string)$xml->TailscaleEnabled) === 'true' => 'it uses Tailscale',
            trim((string)$xml->ExtraNetworks) !== '' => 'it has extra networks',
            // Unraid's rebuild script starts what it makes
            !$c['Running'] => 'it is stopped',
            default => null,
        };
    }

    /** Pulls a tag through Unraid's client. Null when Docker then has the tag's image, else why not; $digest gets the digest Docker named, or null */
    public function pull(string $tag, ?string &$digest = null): ?string
    {
        $error = null;
        $ended = false;
        $digest = null;
        $this->client->pullImage($tag, function ($line) use (&$error, &$ended, &$digest) {
            $said = json_decode((string)$line, true);
            if (!is_array($said)) return;
            // Docker refuses a pull with "message" before the stream starts and with "error" inside it
            foreach (['error', 'message'] as $key) {
                if (is_string($said[$key] ?? null) && $said[$key] !== '') $error ??= $said[$key];
            }
            $status = is_string($said['status'] ?? null) ? $said['status'] : '';
            if (str_starts_with($status, 'Status: ')) $ended = true;
            if (preg_match('/^Digest: (sha256:[0-9a-f]{64})$/', $status, $m)) $digest = $m[1];
        });
        if ($error === null && !$ended) return 'Docker ended the pull without a result';
        if ($error === null && $this->imageOf($tag) === null) return 'Docker has no image for the tag after the pull';
        return $error;
    }

    /** Records a pulled digest as the tag's local and remote version, as Unraid's own pull does. True when Unraid then reads the tag as up to date */
    public function record(string $tag, string $digest): bool
    {
        $flags = new \DockerUpdate();
        $flags->setUpdateStatus($tag, $digest);
        return $flags->getUpdateStatus($tag) === true;
    }
}
