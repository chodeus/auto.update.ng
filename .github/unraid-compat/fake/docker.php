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
        ?: ['containers' => [], 'images' => [], 'remote' => [], 'networks' => ['bridge' => 'bridge', 'host' => 'host', 'none' => 'null'], 'made' => 0];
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

// An image by tag, by sha256:<id>, or by an id prefix of 12 or more
function fake_image(array $s, string $ref): ?int {
    $hex = preg_replace('/^sha256:/', '', $ref);
    foreach ($s['images'] as $i => $img) {
        if (in_array(fake_ref($ref), $img['RepoTags'], true) || (strlen($hex) >= 12 && str_starts_with($img['Id'], "sha256:$hex"))) return $i;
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
    return [$c['Net'] => ['IPAddress' => $c['Status'] === 'running' && $c['Net'] !== 'host' ? '172.17.0.2' : '']];
}

function fake_listed(array $s, array $c): array {
    $tagged = fake_image($s, $c['Ref']);
    $status = ['running' => 'Up 2 hours', 'exited' => 'Exited (0) 2 hours ago', 'created' => 'Created'][$c['Status']];
    return [
        'Id' => $c['Id'], 'Names' => ["/{$c['Name']}"], 'ImageID' => $c['ImageID'], 'Command' => 'sleep infinity', 'Created' => $c['Created'],
        // Docker names the image by Id once its tag has moved to another image
        'Image' => $tagged !== null && $s['images'][$tagged]['Id'] === $c['ImageID'] ? $c['Ref'] : $c['ImageID'],
        'Labels' => (object)$c['Labels'], 'State' => $c['Status'], 'Status' => $status,
        'HostConfig' => ['NetworkMode' => $c['Net']], 'NetworkSettings' => ['Networks' => (object)fake_networks($c)],
    ];
}

function fake_inspected(array $c): array {
    $up = $c['Status'] === 'running';
    return [
        'Id' => $c['Id'], 'Name' => "/{$c['Name']}", 'Image' => $c['ImageID'],
        'State' => ['Status' => $c['Status'], 'Running' => $up, 'Paused' => false, 'Pid' => $up ? 4242 : 0],
        'Config' => ['Image' => $c['Ref'], 'Labels' => (object)$c['Labels'], 'ExposedPorts' => null],
        'HostConfig' => ['NetworkMode' => $c['Net'], 'Binds' => null, 'CpusetCpus' => '', 'PortBindings' => (object)[]],
        'NetworkSettings' => ['Networks' => (object)fake_networks($c)],
    ];
}

function fake_pull(array &$s, string $tag): ?array {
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
    return [200, [...$lines, ['status' => "Digest: {$remote['Digest']}"], ['status' => 'Status: ' . ($new ? 'Downloaded newer image for ' : 'Image is up to date for ') . $tag]]];
}

function fake_power(array &$s, string $ref, string $verb): array {
    $i = fake_container($s, $ref);
    if ($i === null) return [404, [['message' => "No such container: $ref"]]];
    $c = &$s['containers'][$i];
    if (($c['Status'] === 'running') === ($verb === 'start')) return [304, []];
    $c['Status'] = $verb === 'start' ? 'running' : 'exited';
    return [204, []];
}

// [status, one JSON value per body line], or null for a request this fake does not know
function fake_engine(array &$s, string $method, string $target): ?array {
    if (isset($s['answers']["$method $target"])) return [$s['answers']["$method $target"][0], [['message' => $s['answers']["$method $target"][1]]]];
    $path = (string)parse_url($target, PHP_URL_PATH);
    parse_str((string)parse_url($target, PHP_URL_QUERY), $query);
    if ("$method $target" === 'GET /containers/json?all=1') return [200, [array_map(fn($c) => fake_listed($s, $c), $s['containers'])]];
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
    if ($method === 'POST' && preg_match('#^/containers/([^/]+)/(start|stop)$#', $path, $m) && !array_diff(array_keys($query), $m[2] === 'stop' ? ['t'] : [])) {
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
    $labels = [];
    while ($args && $image === null) {
        $word = array_shift($args);
        if ($run && $word === '-d') continue;
        // Docker's end of options, which Unraid writes before the image from 7.4.2
        if ($word === '--') { $image = array_shift($args); continue; }
        if (in_array($word, ['-e', '-l', '-p', '-v', '--pids-limit'], true)) {
            $value = (string)array_shift($args);
            if ($word === '-l') $labels[explode('=', $value, 2)[0]] = explode('=', $value, 2)[1] ?? '';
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
    // A real Docker would pull a missing image; this one is asked only for images it has, on networks it has
    if (!preg_match('/^[a-zA-Z0-9][a-zA-Z0-9_.-]+$/', (string)$name) || $at === null || !isset($s['networks'][$net])) return null;
    if (fake_container($s, $name) !== null) {
        return [$run ? 125 : 1, '', "Error response from daemon: Conflict. The container name \"/$name\" is already in use.\n"];
    }
    $made = ++$s['made'];
    $id = fake_id('container', "$made $name");
    $s['containers'][] = ['Id' => $id, 'Name' => $name, 'Ref' => $image, 'ImageID' => $s['images'][$at]['Id'], 'Status' => $run ? 'running' : 'created',
        'Net' => $net, 'Labels' => $labels, 'Created' => 1700000000 + $made];
    return [0, "$id\n", ''];
}

// [exit status, stdout, stderr], or null for a command line this fake does not know
function fake_cli(array &$s, array $args): ?array {
    if (in_array($args[0] ?? '', ['create', 'run'], true)) return fake_create($s, array_slice($args, 1), $args[0] === 'run');
    $list = fn(array $names) => [0, $names ? implode("\n", $names) . "\n" : '', ''];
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
    });
    exit(0);
}
// `answer <method> <target> <status> <message>`: Docker answers that request so; `answer <method> <target>` ends it
if ($mode === 'answer' && in_array(count($args), [2, 4], true)) {
    fake_state(function (array &$s) use ($args) {
        if (count($args) === 4) $s['answers']["$args[0] $args[1]"] = [(int)$args[2], $args[3]];
        else unset($s['answers']["$args[0] $args[1]"]);
    });
    exit(0);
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
fwrite(STDERR, "usage: docker.php serve | cli <docker arguments> | remote <tag> <label> [unchecked] | remote <tag> error <status> <text>"
    . " | answer <method> <target> [<status> <message>]\n");
exit(2);
