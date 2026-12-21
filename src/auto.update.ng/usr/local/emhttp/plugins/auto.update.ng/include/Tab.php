<?php
// One tab, required by its .page file: $aung is its AutoUpdateNG\Page, $aungList its Choices, $dockercfg from Unraid's DockerClient.php (Docker tab).
// A row is a label and ONE value. A label with help is a span with the role of a button, not a <button>: a theme or custom
// sheet that styles every button (often with !important) cannot turn it into one. Apply is a button: Unraid switches off every input valued Apply.
use AutoUpdateNG\Page;
?>
<form class="aung" data-area="<?=$aung->area?>" autocomplete="off" onsubmit="return false">
<?=$aung->paused()?>
<?=$aung->imported()?>
<?=$aung->problem()?>
<?=$aung->summary($aungList)?>
<div class="aung-columns">
<section>
<h3><?=Page::icon('clock')?>Schedule</h3>
<div class="aung-row"><span>Run</span><select name="schedule" aria-label="Run"><?=$aung->options('schedule')?></select></div>
<div class="aung-row"><span>Day</span><select name="weekday" aria-label="Day"><?=$aung->options('weekday')?></select></div>
<div class="aung-row"><span class="aung-help" role="button" tabindex="0" aria-expanded="false">Day of month</span><select name="day" aria-label="Day of month"><?=$aung->options('day')?></select>
<blockquote class="inline_help">Day 1 to 28: every month has them. For day 29, 30 or 31, use a custom cron line.</blockquote></div>
<div class="aung-row"><span>Time</span><span class="aung-pair"><select name="hour" aria-label="Hour"><?=$aung->options('hour')?></select> : <select name="minute" aria-label="Minute"><?=$aung->options('minute')?></select></span></div>
<div class="aung-row"><span class="aung-help" role="button" tabindex="0" aria-expanded="false">Cron line</span><input type="text" name="cron" aria-label="Cron line" value="<?=$aung->value('cron')?>">
<blockquote class="inline_help">Five fields with one space between them: minute, hour, day of month, month, day of week (0 is Sunday). Numbers only, with <code>* , - /</code>. <a href="https://github.com/chodeus/auto.update.ng/blob/main/docs/schedules.md">Examples</a>.</blockquote></div>
</section>
<section>
<h3><?=Page::icon('options')?>Options</h3>
<div class="aung-row"><span class="aung-help" role="button" tabindex="0" aria-expanded="false">Update</span><span class="aung-mode" role="radiogroup" aria-label="Update">
<?foreach (['all' => 'All', 'selected' => 'Selected'] as $aungMode => $aungText):?>
<label><input type="radio" name="mode" value="<?=$aungMode?>"<?=$aung->settings['mode'] === $aungMode ? ' checked' : ''?>><span><?=$aungText?></span></label>
<?endforeach;?>
</span>
<blockquote class="inline_help"><?=$aung->area === 'docker'
    ? 'All updates every container in the list that can be updated, and each one added later. Selected updates only the containers switched on.'
    : 'All updates every plugin in the list that can be updated, each one added later, and the language packs. Selected updates only the plugins switched on.'?></blockquote></div>
<?if ($aung->area === 'plugins'):?>
<div class="aung-row"><span class="aung-help" role="button" tabindex="0" aria-expanded="false">Wait before installing</span><span class="aung-pair"><input type="number" name="delay" min="0" max="<?=AutoUpdateNG\Settings::MAX_DELAY?>" aria-label="Days to wait before installing" value="<?=$aung->value('delay')?>"> days</span>
<blockquote class="inline_help">Days a new version waits before it is installed, counted from the date in its version number, or from the run that first saw it when that is earlier or the number is no date. 0 installs it on the next run.</blockquote></div>
<?endif;?>
<div class="aung-row"><span>Notifications</span><input type="checkbox" name="notify" role="switch" aria-label="Notifications"<?=$aung->settings['notify'] ? ' checked' : ''?>></div>
<?if ($aung->area === 'docker'):?>
<div class="aung-row"><span>Stop timeout</span><span><?=Page::stopTimeout($dockercfg)?> (<a href="/Settings/DockerSettings">Unraid's Docker setting</a>)</span></div>
<?endif;?>
</section>
<?if ($aung->area === 'docker'):?>
<section>
<h3><?=Page::icon('scripts')?>Scripts</h3>
<div class="aung-row"><span>Before the run</span><span><?=$aung->hook('before-all')?></span></div>
<div class="aung-row"><span>After the run</span><span><?=$aung->hook('after-all')?></span></div>
<p>Optional. Your own scripts can run before and after a run, and before and after one container's update. They are files on the flash drive and are not edited here: <a href="https://github.com/chodeus/auto.update.ng/blob/main/docs/hooks.md">Hooks shows how</a>.</p>
</section>
<?endif;?>
</div>
<?=$aungList->html()?>
<div class="aung-foot"><button type="button" name="apply" disabled>Apply</button><input type="button" value="Done" onclick="done()"><span class="aung-status" role="status"></span></div>
</form>
