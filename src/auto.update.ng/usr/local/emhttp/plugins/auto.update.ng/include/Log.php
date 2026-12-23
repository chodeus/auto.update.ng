<?php
// The Log tab, and an update's window (now=1), ask here again every few seconds. It only reads, so it answers a GET: Unraid's prepend file checks the token of a POST alone.
namespace AutoUpdateNG;

foreach (['State', 'Lock', 'Report', 'Cron', 'Page', 'LogTab'] as $file) require_once __DIR__ . "/$file.php";

$area = $_GET['area'] ?? null;
if (!is_string($area) || !isset(Cron::JOBS[$area])) {
    http_response_code(400);
    exit;
}
header('Content-Type: application/json');
// A program's error line is not always UTF-8
echo json_encode(LogTab::read($area, ($_GET['now'] ?? '') === '1'), JSON_INVALID_UTF8_SUBSTITUTE);
