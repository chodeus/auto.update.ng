// The settings page's script. Both tabs are one page and one save: it loads after the last tab (AutoUpdateNGPlugins.page).
(() => {
  const UNCONFIRMED = 'The save was not confirmed. Reload the page to see what is saved.';
  // The schedules that use each row, by the name of a control in the row
  const ROWS = {weekday: ['weekly'], day: ['monthly'], hour: ['daily', 'weekly', 'monthly'], cron: ['custom']};
  const forms = [...document.querySelectorAll('form.aung')];
  const switches = form => [...form.querySelectorAll('input[role=switch][name=selected]')];
  const can = sw => !sw.closest('li').classList.contains('aung-not');

  /** One tab's settings as Settings::save takes them */
  function settings(form) {
    const f = form.elements;
    const out = {schedule: f.schedule.value, mode: f.mode.value, notify: f.notify.checked};
    for (const name of ['hour', 'minute', 'weekday', 'day']) out[name] = Number(f[name].value);
    // A line typed under another schedule is not on the page: the saved one stays
    out.cron = out.schedule === 'custom' ? f.cron.value.trim().replace(/\s+/g, ' ') : f.cron.defaultValue;
    // No number is NaN, which goes as null: the server refuses it
    if (f.delay) out.delay = f.delay.valueAsNumber;
    // A hidden input is a saved name of a list that could not be read: see Choices::html()
    out.selected = [...form.querySelectorAll('[name=selected]')].filter(i => i.type === 'hidden' || i.hasAttribute('data-chosen')).map(i => i.value);
    return out;
  }
  const all = () => JSON.stringify(Object.fromEntries(forms.map(form => [form.dataset.area, settings(form)])));

  /** A tab follows its controls: the rows of its schedule, its switches and count, and its filter */
  function show(form) {
    const f = form.elements, every = f.mode.value === 'all';
    for (const [name, schedules] of Object.entries(ROWS)) {
      const value = f[name].closest('dd'), row = [value.previousElementSibling, value];
      // The help of a row is the blockquote after the dl it ends
      const help = value.parentElement.nextElementSibling;
      if (!value.nextElementSibling && help?.matches('blockquote')) row.push(help);
      for (const part of row) part.hidden = !schedules.includes(f.schedule.value);
    }
    // The rule of Choices::html()
    for (const sw of switches(form)) {
      const chosen = sw.hasAttribute('data-chosen');
      sw.checked = every ? can(sw) : chosen;
      sw.disabled = every || !(can(sw) || chosen);
    }
    // No count when the list could not be read, and no filter for a list with no row
    const count = form.querySelector('.aung-count'), filter = form.querySelector('.aung-filter');
    if (count) count.textContent = every ? count.dataset.all : switches(form).filter(sw => sw.checked && can(sw)).length + count.dataset.of;
    if (!filter) return;
    const rows = [...form.querySelectorAll('.aung-choices li')];
    for (const row of rows) {
      const text = row.querySelector('label').textContent + ' ' + (row.querySelector('.aung-detail')?.textContent ?? '');
      row.hidden = !text.toLowerCase().includes(filter.value.trim().toLowerCase());
    }
    form.querySelector('.aung-none').hidden = rows.some(row => !row.hidden);
  }

  // What the page held as it loaded; nothing when it shows the defaults for a file it could not use (Page::problem()), so Apply is on at once.
  // Read from the live controls: the form's autocomplete=off (Tab.php) keeps a browser from refilling unsaved values on Back or reload
  const loaded = document.querySelector('form.aung [role=alert]') ? null : all();
  /** Apply is on in both tabs while the page differs from what it loaded; problem is what a failed save answered */
  function state(problem = '') {
    const unsaved = all() !== loaded;
    for (const form of forms) {
      form.elements.apply.disabled = !unsaved;
      const status = form.querySelector('.aung-status');
      status.textContent = problem || (unsaved ? 'Unsaved changes' : '');
      status.classList.toggle('red-text', problem !== '');
    }
  }

  function save() {
    for (const form of forms) form.elements.apply.disabled = true;
    // Unraid's page adds its token to every post. Only an answer that says saved is a save: see Save.php
    $.post('/plugins/auto.update.ng/include/Save.php', {settings: all()}, null, 'json')
      .done(answer => answer?.saved === true ? location.reload() : state(answer?.error || UNCONFIRMED))
      .fail(() => state(UNCONFIRMED));
  }

  for (const form of forms) {
    for (const type of ['input', 'change']) {
      form.addEventListener(type, event => {
        if (event.target.name === 'selected') event.target.toggleAttribute('data-chosen', event.target.checked);
        show(form);
        state();
      });
    }
    form.elements.apply.addEventListener('click', save);
    show(form);
  }
  state();
})();
