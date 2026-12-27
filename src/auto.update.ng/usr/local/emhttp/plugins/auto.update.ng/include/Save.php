<?php
// The settings page posts here. Unraid's prepend file checks the token of a POST and of nothing else: only a POST saves.
namespace AutoUpdateNG;

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    http_response_code(405);
    exit;
}
foreach (['State', 'Settings', 'Policies', 'Cron', 'Guard', 'Import'] as $file) require_once __DIR__ . "/$file.php";

$sent = $_POST['settings'] ?? null;
try {
    $settings = Settings::save(is_string($sent) ? json_decode($sent, true) : null);
    // A save ends the notice of the one-time import
    Import::forget();
    $error = Cron::apply($settings);
    if ($error !== null) $error = "The settings are saved, but the schedule could not be set: $error";
} catch (\RuntimeException $e) {
    $settings = null;
    $error = $e->getMessage();
}
header('Content-Type: application/json');
// saved is true only when the file was read back and the schedule is in force
echo json_encode(['saved' => $error === null, 'settings' => $settings, 'error' => $error]);
