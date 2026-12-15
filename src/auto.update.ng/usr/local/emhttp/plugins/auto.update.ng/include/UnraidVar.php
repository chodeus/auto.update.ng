<?php
// Prepended to Unraid's rebuild_container, which never loads $var: its xmlToCommand writes TZ and HOST_HOSTNAME from it
$var = parse_ini_file('/var/local/emhttp/var.ini');
