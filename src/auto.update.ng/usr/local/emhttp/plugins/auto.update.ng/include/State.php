<?php
namespace AutoUpdateNG;

/** One JSON file of the plugin's own on the flash, written only when its data changed. */
final class State
{
    public const DIR = '/boot/config/plugins/auto.update.ng';
    public array $data = [];
    /** The file is there and does not hold what this class writes: the data starts empty */
    public readonly bool $unreadable;
    private ?array $saved = [];

    public function __construct(public readonly string $file)
    {
        $data = json_decode((string)@file_get_contents($file), true);
        $this->unreadable = file_exists($file) && !is_array($data);
        $this->data = is_array($data) ? $data : [];
        // An unreadable file is written again even when the data stays empty
        $this->saved = $this->unreadable ? null : $this->data;
    }

    /** Takes the new data. False when the file cannot be written */
    public function save(array $data): bool
    {
        $this->data = $data;
        if ($data === $this->saved) return true;
        $tmp = "$this->file.tmp";
        // A program's error line is not always UTF-8
        $json = json_encode($data, JSON_PRETTY_PRINT | JSON_INVALID_UTF8_SUBSTITUTE);
        if ($json === false || @file_put_contents($tmp, "$json\n") === false || !@rename($tmp, $this->file)) return false;
        $this->saved = $data;
        return true;
    }
}
