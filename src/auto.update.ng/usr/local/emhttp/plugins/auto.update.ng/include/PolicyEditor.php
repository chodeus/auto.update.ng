<?php
namespace AutoUpdateNG;

/** The Docker tab's policies: their rows, and the options of each select that names one. settings.js edits them. Every name is escaped here. */
final class PolicyEditor
{
    /** The <option> elements for a select of policies, $chosen selected. $default: the default policy's name, for a container's select, where '' is no choice of its own */
    public static function options(array $policies, string $chosen, ?string $default = null): string
    {
        $listed = array_column($policies, 'name', 'id');
        $out = $default === null ? '' : self::option('', "Default: $default", $chosen);
        // An id from the file that no policy has: shown, and kept until the user chooses
        if ($chosen !== '' && !isset($listed[$chosen])) $out .= self::option($chosen, 'Missing policy', $chosen);
        foreach ($listed as $id => $name) $out .= self::option((string)$id, $name, $chosen);
        return $out;
    }

    private static function option(string $value, string $text, string $chosen): string
    {
        return '<option value="' . Page::esc($value) . '"' . ($value === $chosen ? ' selected' : '') . '>' . Page::esc($text) . '</option>';
    }

    /** A policy's row; for null the empty one that Add policy copies */
    public static function row(?array $policy): string
    {
        $policy ??= ['id' => '', 'name' => '', 'action' => 'auto', 'days' => 3];
        $actions = '';
        foreach (Settings::ACTIONS as $action => $text) $actions .= "<option value=\"$action\"" . ($action === $policy['action'] ? ' selected' : '') . ">$text</option>";
        // Unraid's own script reads the state of every field but those of class lock
        return '<li data-id="' . Page::esc($policy['id']) . '"><label class="aung-policy-name"><span>Name</span> <input type="text" name="policy-name" maxlength="' . Settings::MAX_NAME . '" value="' . Page::esc($policy['name']) . '"></label>'
            . " <label><span>New version</span> <select name=\"policy-action\">$actions</select></label>"
            . ' <label class="aung-policy-days"><span>Wait</span> <span class="aung-pair"><input type="number" name="policy-days" min="0" max="' . Settings::MAX_DELAY . "\" value=\"{$policy['days']}\" aria-label=\"Days to wait\"> days</span></label>"
            . ' <span class="aung-policy-end"><span class="aung-badge" hidden>Default</span> <span class="aung-used"></span> <button type="button" class="aung-delete">Delete</button></span>'
            . ' <p class="aung-invalid" role="alert" hidden></p></li>';
    }
}
