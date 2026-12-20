<?php
// registry.test for the harness: `serve <folder>` answers 127.0.0.1:443; `hold <folder> <repository> <tag> <label>` makes the tag a new image of <folder>/base;
// `repush <folder> <repository> <tag>` gives the tag's manifest a new digest and keeps its config and layers, so its image.
// A file <folder>/<repository>/refused holding "<GET|HEAD|ANY> <status> <CODE> <message>" refuses that request for the repository's manifests.
const MANIFEST = 'application/vnd.oci.image.manifest.v1+json';

function registry_hold(string $root, string $name, string $tag, string $label): void {
    $base = json_decode((string)@file_get_contents("$root/base/manifest.json"), true)[0] ?? null;
    if (!$base) { fwrite(STDERR, "registry: no saved image under $root/base\n"); exit(2); }
    @mkdir("$root/blobs");
    $put = function (string $bytes) use ($root): array {
        $hex = hash('sha256', $bytes);
        file_put_contents("$root/blobs/$hex", $bytes);
        return ['digest' => "sha256:$hex", 'size' => strlen($bytes)];
    };
    // As objects: an empty JSON object must stay one for Docker
    $config = json_decode((string)file_get_contents("$root/base/{$base['Config']}"));
    $config->config->Labels = (object)['version' => $label];
    $config->config->Cmd = ['sleep', 'infinity'];
    $config->config->StopSignal = 'SIGKILL';
    $layers = array_map(fn($layer) => ['mediaType' => 'application/vnd.oci.image.layer.v1.tar'] + $put((string)file_get_contents("$root/base/$layer")), $base['Layers']);
    $manifest = ['schemaVersion' => 2, 'mediaType' => MANIFEST, 'layers' => $layers,
        'config' => ['mediaType' => 'application/vnd.oci.image.config.v1+json'] + $put(json_encode($config, JSON_UNESCAPED_SLASHES))];
    @mkdir("$root/$name/tags", 0777, true);
    file_put_contents("$root/$name/tags/$tag", substr($put(json_encode($manifest, JSON_UNESCAPED_SLASHES))['digest'], 7));
}

// An annotation changes the manifest's bytes and so its digest; the image Id is its config's digest, which stays
function registry_repush(string $root, string $name, string $tag): void {
    $hex = trim((string)@file_get_contents("$root/$name/tags/$tag"));
    $manifest = json_decode((string)@file_get_contents("$root/blobs/$hex"), true);
    if (!is_array($manifest) || !isset($manifest['config'])) { fwrite(STDERR, "registry: no manifest for $name:$tag\n"); exit(2); }
    $manifest['annotations']['repushed'] = (string)((int)($manifest['annotations']['repushed'] ?? 0) + 1);
    $bytes = json_encode($manifest, JSON_UNESCAPED_SLASHES);
    file_put_contents("$root/blobs/" . hash('sha256', $bytes), $bytes);
    file_put_contents("$root/$name/tags/$tag", hash('sha256', $bytes));
}

// [status, headers, body]
function registry_answer(string $root, string $method, string $target): array {
    $no = fn(int $status, string $code, string $message) => [$status, "Content-Type: application/json\r\n", json_encode(['errors' => [['code' => $code, 'message' => $message]]])];
    if (!in_array($method, ['GET', 'HEAD'], true)) return $no(405, 'UNSUPPORTED', 'this registry only answers pulls');
    if ($target === '/v2/') return [200, "Content-Type: application/json\r\n", '{}'];
    if (!preg_match('#^/v2/([a-z0-9/._-]+)/(manifests|blobs)/([A-Za-z0-9:._-]+)$#', $target, $m) || str_contains($m[1], '..')) return $no(404, 'NAME_UNKNOWN', 'no such page');
    [, $name, $kind, $ref] = $m;
    $refused = explode(' ', trim((string)@file_get_contents("$root/$name/refused")), 4);
    if ($kind === 'manifests' && in_array($refused[0], [$method, 'ANY'], true)) return $no((int)$refused[1], $refused[2], $refused[3]);
    $hex = str_starts_with($ref, 'sha256:') ? substr($ref, 7) : trim((string)@file_get_contents("$root/$name/tags/$ref"));
    if (!preg_match('/^[0-9a-f]{64}$/', $hex) || !is_file("$root/blobs/$hex")) {
        return $kind === 'blobs' ? $no(404, 'BLOB_UNKNOWN', 'blob unknown to registry') : $no(404, 'MANIFEST_UNKNOWN', 'manifest unknown');
    }
    return [200, 'Content-Type: ' . ($kind === 'blobs' ? 'application/octet-stream' : MANIFEST) . "\r\nDocker-Content-Digest: sha256:$hex\r\n", (string)file_get_contents("$root/blobs/$hex")];
}

[, $mode, $root] = array_pad($argv, 3, '');
if ($mode === 'hold' && $argc === 6) { registry_hold($root, $argv[3], $argv[4], $argv[5]); exit(0); }
if ($mode === 'repush' && $argc === 5) { registry_repush($root, $argv[3], $argv[4]); exit(0); }
if ($mode === 'serve' && $argc === 3) {
    $tls = stream_context_create(['ssl' => ['local_cert' => "$root/registry.pem"]]);
    $server = stream_socket_server('ssl://127.0.0.1:443', $errno, $error, STREAM_SERVER_BIND | STREAM_SERVER_LISTEN, $tls);
    if (!$server) { fwrite(STDERR, "registry: $error\n"); exit(2); }
    while (true) {
        $conn = @stream_socket_accept($server, -1);
        if (!$conn) continue;
        $request = (string)fgets($conn);
        while (($line = fgets($conn)) !== false && rtrim($line) !== '');
        [$method, $target] = array_pad(explode(' ', trim($request)), 2, '');
        [$status, $headers, $body] = registry_answer($root, $method, $target);
        file_put_contents("$root/log", "$method $target $status\n", FILE_APPEND);
        fwrite($conn, "HTTP/1.1 $status Registry\r\n{$headers}Docker-Distribution-Api-Version: registry/2.0\r\nContent-Length: " . strlen($body) . "\r\nConnection: close\r\n\r\n" . ($method === 'HEAD' ? '' : $body));
        fclose($conn);
    }
}
fwrite(STDERR, "usage: registry.php serve <folder> | hold <folder> <repository> <tag> <label> | repush <folder> <repository> <tag>\n");
exit(2);
