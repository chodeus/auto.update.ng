<?php
// One tab of the settings page, required by its .page file. $aung is the tab's AutoUpdateNG\Page and $aungList its AutoUpdateNG\Choices;
// the Docker tab has loaded Unraid's DockerClient.php ($dockercfg).
// A row is a label and ONE value. A label with help is a button, its help Unraid's own inline help: the Help button shows it too.
// Apply is a button element: once the page is ready, Unraid's own script switches off every input whose value is Apply.
use AutoUpdateNG\Page;
?>
<form class="aung" data-area="<?=$aung->area?>" autocomplete="off" onsubmit="return false">
<?=$aung->paused()?>
<?=$aung->imported()?>
<?=$aung->problem()?>
<?=$aung->schedule()?>
<?=$aung->lastRun()?>
<div class="aung-columns">
<div class="aung-side">
<section>
<h3><?=Page::icon('clock')?>Schedule</h3>
<div class="aung-row"><span>Run</span><select name="schedule" aria-label="Run"><?=$aung->options('schedule')?></select></div>
<div class="aung-row"><span>Day</span><select name="weekday" aria-label="Day"><?=$aung->options('weekday')?></select></div>
<div class="aung-row"><button type="button">Day of month</button><select name="day" aria-label="Day of month"><?=$aung->options('day')?></select>
<blockquote class="inline_help">Day 1 to 28: every month has them. For day 29, 30 or 31, use a custom cron line.</blockquote></div>
<div class="aung-row"><span>Time</span><span class="aung-pair"><select name="hour" aria-label="Hour"><?=$aung->options('hour')?></select> : <select name="minute" aria-label="Minute"><?=$aung->options('minute')?></select></span></div>
<div class="aung-row"><button type="button">Cron line</button><input type="text" name="cron" aria-label="Cron line" value="<?=$aung->value('cron')?>">
<blockquote class="inline_help">Five fields with one space between them: minute, hour, day of month, month, day of week (0 is Sunday). Numbers only, with <code>* , - /</code>. <a href="https://github.com/chodeus/auto.update.ng/blob/main/docs/schedules.md">Examples</a>.</blockquote></div>
</section>
<section>
<h3><?=Page::icon('options')?>Options</h3>
<div class="aung-row"><button type="button">Update</button><span class="aung-mode" role="radiogroup" aria-label="Update">
<?foreach (['all' => 'All', 'selected' => 'Selected'] as $aungMode => $aungText):?>
<label><input type="radio" name="mode" value="<?=$aungMode?>"<?=$aung->settings['mode'] === $aungMode ? ' checked' : ''?>><span><?=$aungText?></span></label>
<?endforeach;?>
</span>
<blockquote class="inline_help"><?=$aung->area === 'docker'
    ? 'All updates every container in the list that can be updated, and each one added later. Selected updates only the containers switched on.'
    : 'All updates every plugin in the list that can be updated, each one added later, and the language packs. Selected updates only the plugins switched on. The Unraid OS is never updated here.'?></blockquote></div>
<?if ($aung->area === 'plugins'):?>
<div class="aung-row"><button type="button">Wait before installing</button><span class="aung-pair"><input type="number" name="delay" min="0" max="<?=AutoUpdateNG\Settings::MAX_DELAY?>" aria-label="Days to wait before installing" value="<?=$aung->value('delay')?>"> days</span>
<blockquote class="inline_help">An update is installed once Auto Update NG has seen it for this many days. 0 installs it on the next run.</blockquote></div>
<?endif;?>
<div class="aung-row"><span>Notifications</span><input type="checkbox" name="notify" role="switch" aria-label="Notifications"<?=$aung->settings['notify'] ? ' checked' : ''?>></div>
<?if ($aung->area === 'docker'):?>
<div class="aung-row"><span>Stop timeout</span><span><?=Page::stopTimeout($dockercfg)?> (<a href="/Settings/DockerSettings">Unraid's Docker setting</a>)</span></div>
</section>
<section>
<h3><?=Page::icon('scripts')?>Scripts</h3>
<div class="aung-row"><span>Before the run</span><span><?=$aung->hook('before-all')?></span></div>
<div class="aung-row"><span>After the run</span><span><?=$aung->hook('after-all')?></span></div>
<p>Optional. Your own scripts can run before and after a run, and before and after one container's update. They are files on the flash drive and are not edited here: <a href="https://github.com/chodeus/auto.update.ng/blob/main/docs/hooks.md">Hooks shows how</a>.</p>
<?endif;?>
</section>
</div>
<?=$aungList->html()?>
</div>
<div class="aung-foot"><button type="button" name="apply" disabled>Apply</button><input type="button" value="Done" onclick="done()"><span class="aung-status" role="status"></span></div>
</form>
