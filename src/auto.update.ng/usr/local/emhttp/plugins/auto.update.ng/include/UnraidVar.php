<?php
// Prepended to Unraid's rebuild_container: its xmlToCommand writes TZ and HOST_HOSTNAME from $var, which only update_container loads
$var = parse_ini_file('/var/local/emhttp/var.ini');
