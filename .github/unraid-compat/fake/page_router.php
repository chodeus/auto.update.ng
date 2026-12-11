<?php
// Router of php -S that routes as Unraid's nginx does (rc.nginx): a file as it is, a .php file after Unraid's
// local_prepend.php, a path that starts with a capital letter to webGui/template.php, anything else a 404.
$_SERVER['DOCUMENT_ROOT'] = '/usr/local/emhttp';
$aungPath = (string)parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
if (is_file($_SERVER['DOCUMENT_ROOT'] . $aungPath) && !str_contains($aungPath, '/.')) {
    if (!str_ends_with($aungPath, '.php')) return false;
} elseif (preg_match('#^/[A-Z]#', $aungPath)) {
    $aungPath = '/webGui/template.php';
} else {
    http_response_code(404);
    return true;
}
$_SERVER['SCRIPT_NAME'] = $_SERVER['PHP_SELF'] = $aungPath;
$_SERVER['SCRIPT_FILENAME'] = $_SERVER['DOCUMENT_ROOT'] . $aungPath;
unset($aungPath);
require '/usr/local/emhttp/webGui/include/local_prepend.php';
require $_SERVER['SCRIPT_FILENAME'];
