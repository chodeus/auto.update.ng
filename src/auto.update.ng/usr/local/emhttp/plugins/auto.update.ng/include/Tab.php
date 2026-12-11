<?php
// One tab of the settings page, loaded through Unraid's parse_file(): Markdown rows with PHP between them. From 7.2 a row's value is a column: put several things in ONE span.
// $aung is the tab's AutoUpdateNG\Page, $aungList its Choices, $dockercfg from Unraid's DockerClient.php (Docker tab). Apply is a button: Unraid switches off every input valued Apply.
?>
<form markdown="1" class="aung" data-area="<?=$aung->area?>" autocomplete="off" onsubmit="return false">
<?=$aung->paused()?>

<?=$aung->imported()?>

<?=$aung->problem()?>

<?=$aung->schedule()?>

<?=$aung->lastRun()?>

Run:
: <select name="schedule" aria-label="Run"><?=$aung->options('schedule')?></select>

Day:
: <select name="weekday" aria-label="Day"><?=$aung->options('weekday')?></select>

Day of month:
: <select name="day" class="narrow" aria-label="Day of month"><?=$aung->options('day')?></select>

> Day 1 to 28: every month has them. For day 29, 30 or 31, use a custom cron line.

Time:
: <span class="flex flex-row items-center gap-2"><select name="hour" class="narrow" aria-label="Hour"><?=$aung->options('hour')?></select> : <select name="minute" class="narrow" aria-label="Minute"><?=$aung->options('minute')?></select></span>

Cron line:
: <input type="text" name="cron" aria-label="Cron line" value="<?=$aung->value('cron')?>">

> Five fields with one space between them: minute, hour, day of month, month, day of week (0 is Sunday). Numbers only, with `* , - /`. [Examples](https://github.com/chodeus/auto.update.ng/blob/main/docs/schedules.md).

<?if ($aung->area === 'plugins'):?>

Wait before installing:
: <span class="flex flex-row items-center gap-2"><input type="number" name="delay" class="narrow" min="0" max="<?=AutoUpdateNG\Settings::MAX_DELAY?>" aria-label="Days to wait before installing" value="<?=$aung->value('delay')?>"> days</span>

> An update is installed once Auto Update NG has seen it for this many days. 0 installs it on the next run.

<?endif;?>

Notifications:
: <input type="checkbox" name="notify" role="switch" aria-label="Notifications"<?=$aung->settings['notify'] ? ' checked' : ''?>>

<?if ($aung->area === 'docker'):?>

Stop timeout:
: <span class="inline-block"><?=AutoUpdateNG\Page::stopTimeout($dockercfg)?> (<a href="/Settings/DockerSettings">Unraid's Docker setting</a>)</span>

Script before the run:
: <?=$aung->hook('before-all')?>

Script after the run:
: <?=$aung->hook('after-all')?>

> Optional. Your own scripts can run before and after a run, and before and after one container's update. They are files on the flash drive and are not edited here: [Hooks shows how](https://github.com/chodeus/auto.update.ng/blob/main/docs/hooks.md).

<?endif;?>

Update:
: <select name="mode" aria-label="Update"><?=$aung->options('mode')?></select>

<?if ($aung->area === 'docker'):?>

> All updates every container in the list that can be updated, and each one added later. Selected updates only the containers switched on.

<?else:?>

> All updates every plugin in the list that can be updated, each one added later, and the language packs. Selected updates only the plugins switched on. The Unraid OS is never updated here.

<?endif;?>

<?=$aungList->html()?>

&nbsp;
: <span class="buttons-spaced"><button type="button" name="apply" disabled>Apply</button><input type="button" value="Done" onclick="done()"><span class="aung-status" role="status"></span></span>
</form>
