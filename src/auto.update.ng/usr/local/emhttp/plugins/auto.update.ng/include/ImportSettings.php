<?php
// Import settings is an explicit action. Unraid validates the token before a POST reaches this endpoint.
namespace AutoUpdateNG;

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    http_response_code(405);
    exit;
}
foreach (['State', 'Settings', 'Policies', 'Guard', 'Hooks', 'Cron', 'Import'] as $file) require_once __DIR__ . "/$file.php";

try {
    $error = Import::once();
} catch (\RuntimeException $e) {
    $error = $e->getMessage();
}
header('Content-Type: application/json');
echo json_encode(['imported' => $error === null, 'error' => $error], JSON_INVALID_UTF8_SUBSTITUTE);
