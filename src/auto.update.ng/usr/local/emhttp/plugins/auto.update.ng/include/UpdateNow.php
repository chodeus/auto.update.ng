<?php
// Update now and Update all on the Docker tab post container names here: a run for them alone starts in the background.
// Unraid's prepend file checks the token of a POST and of nothing else: only a POST starts one.
namespace AutoUpdateNG;

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    http_response_code(405);
    exit;
}
foreach (['State', 'Lock', 'Report', 'Plugins', 'Guard', 'Cron'] as $file) require_once __DIR__ . "/$file.php";

$names = $_POST['names'] ?? null;
// Docker's own rule for a container's name
$named = is_array($names) && $names && !array_filter($names, fn($name) => !is_string($name) || !preg_match('/^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/D', $name));
$job = Cron::JOBS['docker'];
$error = match (true) {
    !$named => 'The server did not get the names of the containers, so nothing was started.',
    Guard::paused() => Guard::LINE . '.',
    Lock::held($job) => 'Another Docker update run is still going, so this one was not started. The Log tab shows that run: try again once it has ended.',
    default => null,
};
$started = false;
if ($error === null) {
    $began = time();
    $pid = (int)exec('setsid ' . implode(' ', array_map('escapeshellarg', [dirname(__DIR__) . "/scripts/$job", ...array_values($names)])) . ' > /dev/null 2>&1 < /dev/null & echo $!');
    // Until the run holds its lock, Log.php answers with the log of the run before it
    for ($i = 0; $i < 100 && is_dir("/proc/$pid") && !Lock::held($job); $i++) usleep(50000);
    $started = Lock::held($job) || (Report::kept('docker', true)->data['time'] ?? 0) >= $began;
    // Still loading after these 5 seconds, it may start yet: with no error, settings.js says that the start is not confirmed
    if (!$started && !is_dir("/proc/$pid")) $error = "The run did not start. Unraid's system log may say why.";
}
header('Content-Type: application/json');
echo json_encode(['started' => $started, 'error' => $error]);
