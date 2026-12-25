<?php
// The tests' Docker: its socket, CLI and the registry of registry.test, state in one JSON file (usage at the end). A request
// it does not know is logged as UNKNOWN and refused; the answers it gives have the form of Docker 29.5's.
const FAKE_STATE = '/var/lib/aung-fake/docker.json';

function fake_log(string $line): void { file_put_contents('/var/log/aung-fakes.log', "docker $line\n", FILE_APPEND | LOCK_EX); }

function fake_id(string $kind, string $label): string { return hash('sha256', "$kind:$label"); }

// Runs $do on the state under a lock and saves what it left
function fake_state(callable $do) {
    $fh = fopen(FAKE_STATE, 'c+');
    flock($fh, LOCK_EX);
    $s = json_decode((string)stream_get_contents($fh), true)
        ?: ['containers' => [], 'images' => [], 'remote' => [], 'networks' => ['bridge' => 'bridge', 'host' => 'host', 'none' => 'null'], 'made' => 0, 'fail' => []];
    $out = $do($s);
    ftruncate($fh, 0);
    rewind($fh);
    fwrite($fh, json_encode($s, JSON_UNESCAPED_SLASHES));
    fclose($fh);
    return $out;
}

// A container by name, or by an Id prefix of 12 or more
function fake_container(array $s, string $ref): ?int {
    $ref = ltrim($ref, '/');
    foreach ($s['containers'] as $i => $c) {
        if ($c['Name'] === $ref || (strlen($ref) >= 12 && str_starts_with($c['Id'], $ref))) return $i;
    }
    return null;
}

// A reference as Docker reads it: a name with no tag is its :latest
function fake_ref(string $ref): string { return preg_match('#:[^/]+$#', $ref) ? $ref : "$ref:latest"; }

// An image by tag, by sha256:<id>, by an id prefix of 12 or more, or by name@sha256:<digest> (a tag before the @ counts for nothing)
function fake_image(array $s, string $ref): ?int {
    $hex = preg_replace('/^sha256:/', '', $ref);
    $pinned = preg_replace('#:[^:/@]+@#', '@', $ref);
    foreach ($s['images'] as $i => $img) {
        if (in_array(fake_ref($ref), $img['RepoTags'], true) || (strlen($hex) >= 12 && str_starts_with($img['Id'], "sha256:$hex"))) return $i;
        if (str_contains($ref, '@') && in_array($pinned, $img['RepoDigests'], true)) return $i;
    }
    return null;
}

// What the registry holds for a tag: what `remote` set, else the local image (nothing newer), else null
function fake_remote(array $s, string $tag): ?array {
    if (isset($s['remote'][$tag])) return $s['remote'][$tag];
    $have = fake_image($s, $tag);
    if ($have === null) return null;
    return ['Id' => $s['images'][$have]['Id'], 'Digest' => substr(strstr($s['images'][$have]['RepoDigests'][0], '@'), 1), 'Check' => true];
}

function fake_networks(array $c): array {
    if (str_starts_with($c['Net'], 'container:')) return [];
    return [$c['Net'] => ['IPAddress' => $c['Status'] === 'running' && $c['Net'] !== 'host' ? '172.17.0.2' : '']];
}

function fake_listed(array $s, array $c): array {
    $tagged = fake_image($s, $c['Ref']);
    $status = ['running' => 'Up 2 hours', 'paused' => 'Up 2 hours (Paused)', 'exited' => 'Exited (0) 2 hours ago', 'created' => 'Created', 'restarting' => 'Restarting (1) 1 second ago'][$c['Status']];
    return [
        'Id' => $c['Id'], 'Names' => ["/{$c['Name']}"], 'ImageID' => $c['ImageID'], 'Command' => 'sleep infinity', 'Created' => $c['Created'],
        // Docker names the image by Id once its tag has moved to another image
        'Image' => $tagged !== null && $s['images'][$tagged]['Id'] === $c['ImageID'] ? $c['Ref'] : $c['ImageID'],
        'Labels' => (object)$c['Labels'], 'State' => $c['Status'], 'Status' => $status,
        'HostConfig' => ['NetworkMode' => $c['Net']], 'NetworkSettings' => ['Networks' => (object)fake_networks($c)],
    ];
}

function fake_inspected(array $c): array {
    $up = in_array($c['Status'], ['running', 'paused', 'restarting'], true);
    return [
        'Id' => $c['Id'], 'Name' => "/{$c['Name']}", 'Image' => $c['ImageID'], 'RestartCount' => $c['Restarts'] ?? 0,
        'State' => ['Status' => $c['Status'], 'Running' => $up, 'Paused' => $c['Status'] === 'paused', 'Restarting' => $c['Status'] === 'restarting',
            'Pid' => in_array($c['Status'], ['running', 'paused'], true) ? 4242 : 0],
        'Config' => ['Image' => $c['Ref'], 'Labels' => (object)$c['Labels'], 'Env' => $c['Env'] ?? [], 'ExposedPorts' => null],
        'HostConfig' => ['NetworkMode' => $c['Net'], 'Binds' => null, 'CpusetCpus' => '', 'PortBindings' => (object)[]],
        'NetworkSettings' => ['Networks' => (object)fake_networks($c)],
    ];
}

// A pull by digest: a version the registry still holds, whatever its tag names now. The image gets no tag from it
function fake_pull_digest(array &$s, string $ref): array {
    $id = $s['held'][$ref] ?? null;
    if ($id === null) return [404, [['message' => 'manifest unknown: manifest unknown']]];
    $at = fake_image($s, $id);
    if ($at === null) {
        $s['images'][] = ['Id' => $id, 'RepoTags' => [], 'RepoDigests' => []];
        $at = array_key_last($s['images']);
    }
    $new = !in_array($ref, $s['images'][$at]['RepoDigests'], true);
    if ($new) $s['images'][$at]['RepoDigests'][] = $ref;
    [$name, $digest] = explode('@', $ref);
    return [200, [['status' => "Pulling from $name", 'id' => $digest], ['status' => "Digest: $digest"], ['status' => 'Status: ' . ($new ? 'Downloaded newer image for ' : 'Image is up to date for ') . $ref]]];
}

function fake_pull(array &$s, string $tag): ?array {
    if (preg_match('#^[^@]+@sha256:[0-9a-f]{64}$#', $tag)) return fake_pull_digest($s, $tag);
    if (!preg_match('#^(.+):([^/:]+)$#', $tag, $m)) return null;
    $remote = fake_remote($s, $tag) ?? ['Error' => "pull access denied for {$m[1]}, repository does not exist or may require 'docker login'", 'Code' => 404];
    // A refusal before the stream starts has Docker's status and a message, and no error line
    if (isset($remote['Error']) && $remote['Code'] !== 200) return [$remote['Code'], [['message' => $remote['Error']]]];
    $lines = [['status' => "Pulling from {$m[1]}", 'id' => $m[2]]];
    if (isset($remote['Error'])) return [200, [...$lines, ['errorDetail' => ['message' => $remote['Error']], 'error' => $remote['Error']]]];
    $have = fake_image($s, $tag);
    $new = $have === null || $s['images'][$have]['Id'] !== $remote['Id'];
    if ($new) {
        // The tag moves: the image it leaves stays, untagged
        foreach ($s['images'] as &$img) $img['RepoTags'] = array_values(array_diff($img['RepoTags'], [$tag]));
        unset($img);
        $at = fake_image($s, $remote['Id']);
        if ($at === null) {
            $s['images'][] = ['Id' => $remote['Id'], 'RepoTags' => [], 'RepoDigests' => ["{$m[1]}@{$remote['Digest']}"]];
            $at = array_key_last($s['images']);
        }
        $s['images'][$at]['RepoTags'][] = $tag;
    }
    // A digest new to the image is added to it, as Docker does for a tag re-pushed with the same image
    $at = fake_image($s, $remote['Id']);
    if (!in_array("{$m[1]}@{$remote['Digest']}", $s['images'][$at]['RepoDigests'], true)) $s['images'][$at]['RepoDigests'][] = "{$m[1]}@{$remote['Digest']}";
    return [200, [...$lines, ['status' => "Digest: {$remote['Digest']}"], ['status' => 'Status: ' . ($new ? 'Downloaded newer image for ' : 'Image is up to date for ') . $tag]]];
}

// Docker's refusal to start a container whose network owner is gone or stopped, else null. A paused owner is no refusal.
function fake_no_network(array $s, array $c): ?array {
    if (!str_starts_with($c['Net'], 'container:')) return null;
    $owner = fake_container($s, substr($c['Net'], 10));
    if ($owner === null) return [500, [['message' => 'joining network namespace of container: No such container: ' . substr($c['Net'], 10)]]];
    $o = $s['containers'][$owner];
    if (in_array($o['Status'], ['running', 'paused'], true)) return null;
    return [409, [['message' => "cannot join network namespace of a non running container: container {$o['Name']} is {$o['Status']}"]]];
}

function fake_power(array &$s, string $ref, string $verb): array {
    $i = fake_container($s, $ref);
    if ($i === null) return [404, [['message' => "No such container: $ref"]]];
    $c = &$s['containers'][$i];
    $no = fn(int $code, string $why) => [$code, [['message' => $why]]];
    $next = ['start' => 'running', 'stop' => 'exited', 'pause' => 'paused', 'unpause' => 'running'][$verb];
    if ($verb === 'pause' && $c['Status'] !== 'running') return $no(409, "container {$c['Id']} is " . ($c['Status'] === 'paused' ? 'already paused' : 'not running'));
    if ($verb === 'unpause' && $c['Status'] !== 'paused') return $no(500, "Container {$c['Id']} is not paused");
    if ($verb === 'start' && $c['Status'] === 'paused') return $no(409, 'cannot start a paused container, try unpause instead');
    if (in_array($verb, ['start', 'stop'], true) && in_array($c['Status'], ['running', 'paused', 'restarting'], true) === ($verb === 'start')) return [304, []];
    $refused = $verb === 'start' ? fake_no_network($s, $c) : null;
    if ($refused) return $refused;
    if ($verb === 'start' && ($s['fail'][$c['Name']][0] ?? null) === 'request') {
        $why = $s['fail'][$c['Name']][1];
        unset($s['fail'][$c['Name']]);
        return $no(500, $why);
    }
    $c['Status'] = $next;
    return [204, []];
}

// DELETE /images/<id>: Docker keeps an image a container uses, unless every such container is stopped and the call is forced
function fake_remove_image(array &$s, string $ref, bool $force): array {
    $i = fake_image($s, $ref);
    if ($i === null) return [404, [['message' => "No such image: $ref"]]];
    $img = $s['images'][$i];
    $no = fn(string $why) => [409, [['message' => 'conflict: unable to delete ' . substr($img['Id'], 7, 12) . " $why"]]];
    foreach ($s['containers'] as $c) {
        if ($c['ImageID'] !== $img['Id']) continue;
        if (in_array($c['Status'], ['running', 'paused', 'restarting'], true)) return $no('(cannot be forced) - image is being used by running container ' . substr($c['Id'], 0, 12));
        if (!$force) return $no('(must be forced) - image is being used by stopped container ' . substr($c['Id'], 0, 12));
    }
    if (count($img['RepoTags']) > 1 && !$force) return $no('(must be forced) - image is referenced in multiple repositories');
    array_splice($s['images'], $i, 1);
    return [200, [[...array_map(fn($t) => ['Untagged' => $t], $img['RepoTags']), ['Deleted' => $img['Id']]]]];
}

// [status, one JSON value per body line], or null for a request this fake does not know
function fake_engine(array &$s, string $method, string $target): ?array {
    if (isset($s['answers']["$method $target"])) return [$s['answers']["$method $target"][0], [['message' => $s['answers']["$method $target"][1]]]];
    $path = (string)parse_url($target, PHP_URL_PATH);
    parse_str((string)parse_url($target, PHP_URL_QUERY), $query);
    // Docker lists the newest container first
    if ("$method $target" === 'GET /containers/json?all=1') return [200, [array_map(fn($c) => fake_listed($s, $c), array_reverse($s['containers']))]];
    if ("$method $target" === 'GET /images/json?all=0') {
        return [200, [array_map(fn($i) => $i + ['ParentId' => '', 'Created' => 1700000000, 'Size' => 1000000], $s['images'])]];
    }
    if ($method === 'GET' && preg_match('#^/containers/([^/?]+)/json$#', $target, $m)) {
        $i = fake_container($s, $m[1]);
        return $i === null ? [404, [['message' => "No such container: {$m[1]}"]]] : [200, [fake_inspected($s['containers'][$i])]];
    }
    if ($method === 'GET' && preg_match('#^/images/([^?]+)/json$#', $target, $m)) {
        $i = fake_image($s, $m[1]);
        return $i === null ? [404, [['message' => "No such image: {$m[1]}"]]] : [200, [$s['images'][$i]]];
    }
    if ($method === 'DELETE' && preg_match('#^/containers/([^/?]+)\?force=1$#', $target, $m)) {
        $i = fake_container($s, $m[1]);
        if ($i === null) return [404, [['message' => "No such container: {$m[1]}"]]];
        array_splice($s['containers'], $i, 1);
        return [204, []];
    }
    if ($method === 'POST' && $path === '/images/create' && array_keys($query) === ['fromImage'] && is_string($query['fromImage'])) {
        return fake_pull($s, $query['fromImage']);
    }
    if ($method === 'POST' && preg_match('#^/images/(sha256:[0-9a-f]{64})/tag$#', $path, $m) && array_keys($query) === ['repo', 'tag']) {
        $at = fake_image($s, $m[1]);
        if ($at === null) return [404, [['message' => "No such image: {$m[1]}"]]];
        $tag = "{$query['repo']}:{$query['tag']}";
        foreach ($s['images'] as &$img) $img['RepoTags'] = array_values(array_diff($img['RepoTags'], [$tag]));
        unset($img);
        $s['images'][$at]['RepoTags'][] = $tag;
        return [201, []];
    }
    if ($method === 'DELETE' && preg_match('#^/images/(sha256:[0-9a-f]+|[0-9a-f]{12,})$#', $path, $m) && in_array($query, [[], ['force' => '1']], true)) {
        return fake_remove_image($s, $m[1], $query !== []);
    }
    if ($method === 'POST' && preg_match('#^/containers/([^/]+)/(start|stop|pause|unpause)$#', $path, $m) && !array_diff(array_keys($query), $m[2] === 'stop' ? ['t'] : [])) {
        return fake_power($s, $m[1], $m[2]);
    }
    return null;
}

// The manifest HEAD of Unraid's update check. A tag set unchecked has no answer there.
function fake_registry(array $s, string $method, string $target): ?array {
    if ($method !== 'HEAD' || !preg_match('#^/v2/(.+)/manifests/([^/?]+)$#', $target, $m)) return null;
    $remote = fake_remote($s, "registry.test/{$m[1]}:{$m[2]}");
    return empty($remote['Check']) ? [404, [], ''] : [200, [], "Docker-Content-Digest: {$remote['Digest']}\r\n"];
}

// `docker create` and `docker run -d` as Unraid's xmlToCommand writes them: --name=, --net= or --network=, -l, and any
// other --option=value as one word; -e, -p, -v and --pids-limit take the next word
function fake_create(array &$s, array $args, bool $run): ?array {
    $name = $net = $image = null;
    $labels = $env = [];
    while ($args && $image === null) {
        $word = array_shift($args);
        if ($run && $word === '-d') continue;
        // Docker's end of options, which Unraid writes before the image from 7.4.2
        if ($word === '--') { $image = array_shift($args); continue; }
        if (in_array($word, ['-e', '-l', '-p', '-v', '--pids-limit'], true)) {
            $value = (string)array_shift($args);
            if ($word === '-l') $labels[explode('=', $value, 2)[0]] = explode('=', $value, 2)[1] ?? '';
            if ($word === '-e') $env[] = $value;
        } elseif (preg_match('/^--(name|net|network)=(.*)$/s', $word, $m)) {
            if ($m[1] === 'name') $name = $m[2]; else $net = $m[2];
        } elseif (str_starts_with($word, '-') && !preg_match('/^--[a-z0-9-]+=/', $word)) {
            return null;
        } elseif (!str_starts_with($word, '-')) {
            $image = $word;
        }
    }
    $net ??= 'bridge';
    $at = fake_image($s, (string)$image);
    // A real Docker would pull a missing image; this one is asked only for images it has, on networks it has or container:
    // ones, which Docker takes with a missing owner too and refuses only at the start
    if (!preg_match('/^[a-zA-Z0-9][a-zA-Z0-9_.-]+$/', (string)$name) || $at === null || !(str_starts_with($net, 'container:') || isset($s['networks'][$net]))) return null;
    // The CLI's words for a refusal: `run` exits 125 and adds a hint, `create` exits 1
    $refused = fn(string $why, string $out = '') => $run
        ? [125, $out, "docker: Error response from daemon: $why\n\nRun 'docker run --help' for more information\n"]
        : [1, $out, "Error response from daemon: $why\n"];
    $taken = fake_container($s, $name);
    if ($taken !== null) {
        $by = $s['containers'][$taken]['Id'];
        return $refused("Conflict. The container name \"/$name\" is already in use by container \"$by\". You have to remove (or rename) that container to be able to reuse that name.");
    }
    [$step, $why] = $s['fail'][$name] ?? [null, null];
    if ($step !== 'request') unset($s['fail'][$name]);
    if ($step === 'create') return $refused($why);
    // Docker stores the owner's full Id; an owner it cannot find stays as written
    $owner = str_starts_with($net, 'container:') ? fake_container($s, substr($net, 10)) : null;
    if ($owner !== null) $net = 'container:' . $s['containers'][$owner]['Id'];
    $made = ++$s['made'];
    $c = ['Id' => fake_id('container', "$made $name"), 'Name' => $name, 'Ref' => $image, 'ImageID' => $s['images'][$at]['Id'], 'Status' => 'created',
        'Net' => $net, 'Labels' => $labels, 'Env' => $env, 'Created' => 1700000000 + $made];
    // A run that cannot start leaves the container created
    $why = $run ? ($step === 'start' ? $why : (fake_no_network($s, $c)[1][0]['message'] ?? null)) : null;
    if ($run && $why === null) $c['Status'] = 'running';
    $s['containers'][] = $c;
    return $why === null ? [0, "{$c['Id']}\n", ''] : $refused($why, "{$c['Id']}\n");
}

// [exit status, stdout, stderr], or null for a command line this fake does not know
function fake_cli(array &$s, array $args): ?array {
    if (in_array($args[0] ?? '', ['create', 'run'], true)) return fake_create($s, array_slice($args, 1), $args[0] === 'run');
    if (count($args) === 3 && $args[0] === 'inspect' && str_starts_with($args[1], '--format=')) {
        $i = fake_container($s, $args[2]);
        if ($i === null) return [1, "\n", "error: no such object: {$args[2]}\n"];
        $c = $s['containers'][$i];
        $networks = implode(' ', array_map(fn($n) => "$n:0xc000000000", array_keys(fake_networks($c))));
        return match (substr($args[1], 9)) {
            '{{.Name}}' => [0, "/{$c['Name']}\n", ''],
            '{{.State.Pid}} {{.NetworkSettings.Networks}}' => [0, fake_inspected($c)['State']['Pid'] . " map[$networks]\n", ''],
            default => null,
        };
    }
    // Unraid 7.4.2 asks this before it starts a container
    if (count($args) === 5 && array_slice($args, 0, 4) === ['inspect', '--type', 'container', '--']) {
        $i = fake_container($s, $args[4]);
        return $i === null ? [1, "[]\n", "Error response from daemon: No such container: {$args[4]}\n"]
            : [0, json_encode([fake_inspected($s['containers'][$i])], JSON_UNESCAPED_SLASHES) . "\n", ''];
    }
    $list = fn(array $names) => [0, $names ? implode("\n", $names) . "\n" : '', ''];
    if ($args === ['network', 'inspect', '--format={{range .IPAM.Config}}{{println .Subnet}}{{end}}', 'br0'] && isset($s['networks']['br0'])) return [0, "192.0.2.0/24\n\n", ''];
    if ($args === ['network', 'ls', '--format={{.Name}}={{.Driver}}']) return $list(array_map(fn($n, $d) => "$n=$d", array_keys($s['networks']), $s['networks']));
    if ($args === ['network', 'ls', '--filter', 'driver=bridge', '--filter', 'driver=macvlan', '--filter', 'driver=ipvlan', '--format={{.Name}}']) {
        return $list(array_keys(array_filter($s['networks'], fn($d) => in_array($d, ['bridge', 'macvlan', 'ipvlan'], true))));
    }
    return null;
}

$mode = $argv[1] ?? '';
$args = array_slice($argv, 2);
if ($mode === 'cli') {
    $out = fake_state(fn(array &$s) => fake_cli($s, $args));
    fake_log(($out === null ? 'UNKNOWN ' : '') . 'cli ' . implode(' ', $args));
    if ($out === null) { fwrite(STDERR, "fake docker: a command, or an image or network in it, this fake does not know\n"); exit(125); }
    echo $out[1];
    fwrite(STDERR, $out[2]);
    exit($out[0]);
}
if ($mode === 'remote' && count($args) >= 2) {
    [$tag, $what, $third, $text] = array_pad($args, 4, null);
    fake_state(function (array &$s) use ($tag, $what, $third, $text) {
        // An error fails the pull and leaves what the registry answers Unraid's update check
        $s['remote'][$tag] = $what === 'error'
            ? ['Error' => (string)$text, 'Code' => (int)$third] + ($s['remote'][$tag] ?? [])
            : ['Id' => 'sha256:' . fake_id('image', $what), 'Digest' => 'sha256:' . fake_id('digest', $what), 'Check' => $third !== 'unchecked'];
        // The registry still has a version by its digest once the tag has moved on
        if ($what !== 'error') $s['held'][preg_replace('#:[^/:]+$#', '', $tag) . "@{$s['remote'][$tag]['Digest']}"] = $s['remote'][$tag]['Id'];
    });
    exit(0);
}
// `gone <label>`: the registry deletes that version
if ($mode === 'gone' && count($args) === 1) {
    fake_state(function (array &$s) use ($args) {
        $s['held'] = array_filter($s['held'] ?? [], fn($ref) => !str_ends_with($ref, '@sha256:' . fake_id('digest', $args[0])), ARRAY_FILTER_USE_KEY);
    });
    exit(0);
}
// `repush <tag>`: the registry holds the tag's image under a new digest, as a rebuild for another platform leaves it
if ($mode === 'repush' && count($args) === 1) {
    $held = false;
    fake_state(function (array &$s) use ($args, &$held) {
        $remote = fake_remote($s, $args[0]);
        if (!isset($remote['Id'], $remote['Digest'])) return;
        $s['remote'][$args[0]] = ['Digest' => 'sha256:' . fake_id('repush', $remote['Digest'])] + $remote;
        $s['held'][preg_replace('#:[^/:]+$#', '', $args[0]) . "@{$s['remote'][$args[0]]['Digest']}"] = $remote['Id'];
        $held = true;
    });
    exit($held ? 0 : 1);
}
// `answer <method> <target> <status> <message>`: Docker answers that request so; `answer <method> <target>` ends it
if ($mode === 'answer' && in_array(count($args), [2, 4], true)) {
    fake_state(function (array &$s) use ($args) {
        if (count($args) === 4) $s['answers']["$args[0] $args[1]"] = [(int)$args[2], $args[3]];
        else unset($s['answers']["$args[0] $args[1]"]);
    });
    exit(0);
}
// `fail <name> create|start <text>`: Docker refuses that step of the next create or run of the name; `fail <name>
// request <text>`: its next start request
if ($mode === 'fail' && count($args) === 3 && in_array($args[1], ['create', 'start', 'request'], true)) {
    fake_state(function (array &$s) use ($args) { $s['fail'][$args[0]] = [$args[1], $args[2]]; });
    exit(0);
}
// `crash <name> [back]`: its process exits and a restart policy restarts it (Docker 29.5.2: running and restarting, Pid 0),
// or with `back` has brought it back up; either way Docker counts the restart
if ($mode === 'crash' && (count($args) === 1 || (count($args) === 2 && $args[1] === 'back'))) {
    $found = fake_state(function (array &$s) use ($args) {
        $i = fake_container($s, $args[0]);
        if ($i === null) return false;
        $s['containers'][$i]['Status'] = count($args) === 2 ? 'running' : 'restarting';
        $s['containers'][$i]['Restarts'] = ($s['containers'][$i]['Restarts'] ?? 0) + 1;
        return true;
    });
    exit($found ? 0 : 1);
}
if ($mode === 'serve') {
    // It replaces the host's Docker socket: only inside docker_lib.sh's container
    if (!is_file('/.dockerenv') || !is_file('/var/run/aung-fake-unraid')) { fwrite(STDERR, "docker.php serve runs only under docker_lib.sh\n"); exit(2); }
    @unlink('/var/run/docker.sock');
    $engine = stream_socket_server('unix:///var/run/docker.sock', $errno, $engineError);
    $tls = stream_context_create(['ssl' => ['local_cert' => '/var/lib/aung-fake/registry.pem']]);
    $registry = stream_socket_server('ssl://127.0.0.1:443', $errno, $registryError, STREAM_SERVER_BIND | STREAM_SERVER_LISTEN, $tls);
    if (!$engine || !$registry) { fwrite(STDERR, "fake docker: $engineError $registryError\n"); exit(2); }
    file_put_contents('/var/run/dockerd.pid', getmypid());
    while (true) {
        $ready = [$engine, $registry];
        $write = $except = null;
        if (!@stream_select($ready, $write, $except, null)) continue;
        foreach ($ready as $server) {
            $conn = @stream_socket_accept($server, 5);
            if (!$conn) continue;
            $request = (string)fgets($conn);
            while (($line = fgets($conn)) !== false && rtrim($line) !== '');
            [$method, $target] = array_pad(explode(' ', trim($request)), 2, '');
            $answer = fake_state(fn(array &$s) => $server === $registry ? fake_registry($s, $method, $target) : fake_engine($s, $method, $target));
            fake_log(($answer === null ? 'UNKNOWN ' : '') . ($server === $registry ? 'registry' : 'socket') . " $method $target");
            [$status, $lines, $headers] = ($answer ?? [404, [['message' => 'page not found']]]) + [2 => ''];
            // One JSON value a line: DockerClient decodes the body line by line
            $body = $method === 'HEAD' ? [] : array_map(fn($l) => json_encode($l, JSON_UNESCAPED_SLASHES) . "\n", $lines);
            // dockerd streams a pull in chunks, one a line, to DockerClient's HTTP/1.1, which reads the chunk lines too
            if ($status === 200 && str_starts_with($target, '/images/create?')) {
                $headers .= "Transfer-Encoding: chunked\r\n";
                $body = [...array_map(fn($l) => dechex(strlen($l)) . "\r\n$l\r\n", $body), "0\r\n\r\n"];
            } else {
                $headers .= 'Content-Length: ' . strlen(implode('', $body)) . "\r\n";
            }
            fwrite($conn, "HTTP/1.1 $status Fake\r\n{$headers}Content-Type: application/json\r\nConnection: close\r\n\r\n" . implode('', $body));
            fclose($conn);
        }
    }
}
fwrite(STDERR, "usage: docker.php serve | cli <docker arguments> | remote <tag> <label> [unchecked] | remote <tag> error <status> <text> | repush <tag> | gone <label>"
    . " | answer <method> <target> [<status> <message>] | fail <name> create|start|request <text> | crash <name> [back]\n");
exit(2);
