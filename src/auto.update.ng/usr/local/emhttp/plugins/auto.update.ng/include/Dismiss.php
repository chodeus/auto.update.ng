<?php
// The Dismiss button of the import's notice posts here. Unraid's prepend file checks the token of a POST and of nothing else.
namespace AutoUpdateNG;

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    http_response_code(405);
    exit;
}
foreach (['State', 'Guard', 'Import'] as $file) require_once __DIR__ . "/$file.php";
header('Content-Type: application/json');
echo json_encode(['dismissed' => Import::forget()]);
