// The settings page's script. Both settings tabs are one page and one save: it loads after both forms, from the Docker tab (AutoUpdateNGDocker.page).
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

  /** The rows of the tab's schedule */
  function showRows(form) {
    const f = form.elements;
    for (const [name, schedules] of Object.entries(ROWS)) f[name].closest('.aung-row').hidden = !schedules.includes(f.schedule.value);
  }

  /** The switches by the rule of Choices::html(), and the count: none when the list could not be read */
  function showSwitches(form) {
    const every = form.elements.mode.value === 'all';
    for (const sw of switches(form)) {
      const chosen = sw.hasAttribute('data-chosen');
      sw.checked = every ? can(sw) : chosen;
      sw.disabled = every || !(can(sw) || chosen);
    }
    const count = form.querySelector('.aung-count');
    if (count) count.textContent = every ? count.dataset.all : switches(form).filter(sw => sw.checked && can(sw)).length + count.dataset.of;
  }

  /** The Update now buttons of the cards Update all takes, those shown and switched on. This plugin goes last, as in a run */
  function ready(form) {
    const cards = switches(form).filter(sw => sw.checked).map(sw => sw.closest('li')).filter(li => !li.hidden);
    const links = cards.map(li => li.querySelector('.aung-pop-update')).filter(link => link);
    return links.sort((a, b) => a.hasAttribute('data-last') - b.hasAttribute('data-last'));
  }
  /** Update all, with how many it takes: hidden with none, not there for a list with no row */
  function showUpdateAll(form) {
    const button = form.querySelector('.aung-update-all');
    if (!button) return;
    const {length} = ready(form);
    button.hidden = length === 0;
    button.querySelector('span').textContent = `Update all (${length})`;
  }

  /** The rows the filter leaves: no filter for a list with no row */
  function showFilter(form) {
    const filter = form.querySelector('.aung-filter');
    if (!filter) return;
    const rows = [...form.querySelectorAll('.aung-choices li')];
    for (const row of rows) {
      const stack = row.closest('.aung-stack')?.querySelector('h5').firstChild.data ?? '';
      const text = [row.querySelector('strong').textContent, row.querySelector('.aung-facts')?.textContent ?? '', stack].join(' ');
      row.hidden = !text.toLowerCase().includes(filter.value.trim().toLowerCase());
    }
    // A Compose stack goes with its last card, and the part of the stacks with its last stack
    for (const part of form.querySelectorAll('.aung-stack, .aung-stacks')) part.hidden = !part.querySelector('li:not([hidden])');
    form.querySelector('.aung-none').hidden = rows.some(row => !row.hidden);
  }
  const show = form => { showRows(form); showSwitches(form); showFilter(form); showUpdateAll(form); };

  // What the page held as it loaded, or null while what the file holds is not known: the defaults shown (Page::problem()), a save unconfirmed.
  // Read from the live controls: the form's autocomplete=off (Tab.php) keeps a browser from refilling unsaved values on Back or reload
  let loaded = document.querySelector('form.aung [data-defaults]') ? null : all();
  /** Apply is on in both tabs while the page differs from what it loaded; problem is what a failed save answered */
  function state(problem = '') {
    const unsaved = all() !== loaded;
    for (const form of forms) {
      form.elements.apply.disabled = !unsaved;
      const status = form.querySelector('.aung-status');
      status.textContent = problem || (unsaved ? 'Unsaved changes' : 'No changes');
      status.classList.toggle('red-text', problem !== '');
    }
  }

  /** Every control is off while a save waits: an edit then would be lost when the saved page reloads */
  function lock(on) {
    for (const form of forms) for (const control of form.elements) control.disabled = on;
    if (!on) forms.forEach(show);
  }

  function save() {
    const sent = all();
    lock(true);
    // Unraid's page adds its token to every post. Only an answer that says saved reloads the page: see Save.php
    $.post('/plugins/auto.update.ng/include/Save.php', {settings: sent}, null, 'json')
      .done(answer => answer?.saved === true ? location.reload() : failed(answer))
      .fail(() => failed(null));
  }
  /** A refusal left the file as it was; a file written without its schedule (settings answered), or no answer, leaves it unknown */
  function failed(answer) {
    lock(false);
    if (!answer?.error || answer.settings) loaded = null;
    state(answer?.error || UNCONFIRMED);
  }

  /** Import only after the user asks; opening or reloading the page never changes saved settings. */
  function importSettings() {
    // loaded is null after a save that was not confirmed: no undo can match it
    if (loaded === null) return state('Reload the page before importing settings.');
    if (all() !== loaded) return state('Apply or undo unsaved changes before importing settings.');
    lock(true);
    const failed = answer => {
      lock(false);
      // lock(false) turned Apply on: it follows the page's changes again
      state();
      for (const status of document.querySelectorAll('.aung-import [role=status]')) {
        status.textContent = answer?.error || 'The import was not confirmed. Reload the page to check, then try again.';
      }
    };
    $.post('/plugins/auto.update.ng/include/ImportSettings.php', {}, null, 'json')
      .done(answer => answer?.imported === true ? location.reload() : failed(answer))
      .fail(() => failed(null));
  }

  /** The import's notice ends for good in both tabs once dismissed, or says it did not */
  function dismiss(button) {
    button.disabled = true;
    $.post('/plugins/auto.update.ng/include/Dismiss.php', {}, null, 'json').always(answer => {
      if (answer?.dismissed === true) return document.querySelectorAll('.aung-notice').forEach(notice => notice.remove());
      button.disabled = false;
      button.nextElementSibling.textContent = 'It could not be dismissed. Try again, or apply a change.';
    });
  }

  /** Updates what these links name, at once: only a plugin's own alert asks first */
  function update(links) {
    if (all() !== loaded) return swal({title: 'Unsaved changes', text: 'Apply or undo them first: an update reloads this page.', type: 'warning'});
    const items = links.map(link => link.dataset);
    const docker = items[0].kind === 'docker';
    const noun = docker ? 'container' : 'plugin';
    const what = items.length === 1 ? `Update ${noun}: ${items[0].title}` : `Update ${items.length} ${noun}s`;
    if (docker) updateContainers(items, what);
    else updatePlugins(items, what);
  }

  /** The plugin's own Docker run, for these alone, and its log as it goes. Unraid's update_container cuts off the containers on an updated one's network, and runs no hook */
  function updateContainers(items, what) {
    const log = '<div class="aung"><section class="aung-log" data-area="docker" data-now data-running><p role="status">Starting the update.</p><pre></pre></section></div>';
    // Esc, or the second click of a double click, would close it with no reload, and the cards would still say update ready
    swal({title: what, text: log, html: true, confirmButtonText: 'Close', closeOnConfirm: false, closeOnCancel: false}, () => location.reload());
    // Close may be where the click was, and takes the focus: a double click or a held Enter must not reload the page
    swal.disableButtons();
    const section = document.querySelector('.sweet-alert .aung-log');
    const failed = answer => { section.querySelector('p').textContent = answer?.error || 'The start was not confirmed. The Log tab shows whether the run goes.'; };
    $.post('/plugins/auto.update.ng/include/UpdateNow.php', {names: items.map(item => item.name)}, null, 'json')
      .done(answer => answer?.started === true ? window.aungFollow(section, 0) : failed(answer))
      .fail(() => failed(null))
      .always(() => swal.enableButtons());
  }

  /** Unraid's own update, whose window reloads the page once closed (refresh); several names go as its Update All Plugins button sends them, with * between */
  function updatePlugins(items, what) {
    const [{name}] = items;
    const one = items.length === 1;
    const open = one ? () => openPlugin('plugin update ' + name, what, name.replace(/\.plg$/, '') + ':update', 'refresh')
      : () => openPlugin('multiplugin update ' + items.map(item => item.name).join('*'), what, '', 'refresh');
    const starting = 'Starting the update';
    const start = () => {
      swal({title: starting, text: what, closeOnCancel: false});
      // Its button is off and takes the focus from the link: a double click or a held Enter starts one update
      swal.disableButtons();
      // A click beside a dialog in its first half second closes it (sweetalert): Unraid's window opens after that
      setTimeout(look, 600);
    };
    // Unraid would run this beside the scheduled run, and two updates of one plugin write the same files
    const look = () => $.getJSON('/plugins/auto.update.ng/include/Log.php', {area: 'plugins'}).always(log => {
      if (log?.running === true) return notStarted('A plugin update run is still going. The Log tab shows that run: try again once it has ended.');
      open();
      // openPlugin says nothing when Unraid starts nothing: this dialog would stay as it is
      setTimeout(() => {
        if (document.querySelector('.sweet-alert h2').textContent === starting) notStarted('Unraid did not start this update. It may still be running another plugin update: try again once that has ended.');
      }, 5000);
    });
    const alert = items.filter(item => item.alert).map(item => (one ? '' : `${item.title}\n\n`) + item.alert).join('\n\n');
    if (alert) showAlert(alert, start);
    else start();
  }

  function notStarted(text) {
    swal({title: 'Not started', text, type: 'warning'});
  }

  /** The new versions' alerts first, with Proceed or Cancel, as Unraid's Update button shows one (openAlert) */
  function showAlert(alert, start) {
    const text = document.createElement('pre');
    text.className = 'aung-alert';
    text.textContent = alert;
    swal({title: 'Alert Message', text: text.outerHTML, html: true, showCancelButton: true, closeOnConfirm: false, confirmButtonText: 'Proceed', cancelButtonText: 'Cancel'}, proceed => proceed && start());
  }

  /** The view is no setting: it changes at once in both tabs, and the cookie keeps it (Choices::view()) */
  function view(chosen) {
    $.cookie(chosen.closest('.aung-view').dataset.cookie, chosen.value, {expires: 3650, path: '/'});
    for (const list of document.querySelectorAll('.aung-choices')) {
      list.classList.add('aung-switching');
      for (const radio of list.querySelectorAll('.aung-view input')) {
        radio.checked = radio.value === chosen.value;
        list.classList.toggle(`aung-${radio.value}`, radio.checked);
      }
      // Laid out now, with no transition: else every popup fades out over the cards
      list.getBoundingClientRect();
      list.classList.remove('aung-switching');
    }
  }
  for (const radio of document.querySelectorAll('.aung-view input')) radio.addEventListener('change', () => view(radio));

  // Unraid 7.0 names no theme colours: the sheet takes the page's own from here, for the Log tab too, which comes after this script
  const page = getComputedStyle(document.body);
  document.documentElement.style.setProperty('--aung-page', page.backgroundColor);
  document.documentElement.style.setProperty('--aung-text', page.color);
  for (const form of forms) {
    form.querySelector('.aung-import button')?.addEventListener('click', importSettings);
    form.querySelector('.aung-dismiss button')?.addEventListener('click', event => dismiss(event.target));
    for (const type of ['input', 'change']) {
      form.addEventListener(type, event => {
        if (event.target.name === 'selected') event.target.toggleAttribute('data-chosen', event.target.checked);
        show(form);
        // The view and the filter are no settings: why a save was refused stays
        if (!event.target.matches('.lock')) state();
      });
    }
    form.elements.apply.addEventListener('click', save);
    form.addEventListener('click', event => {
      const link = event.target.closest('.aung-apply, .aung-update-all');
      if (!link) return;
      event.preventDefault();
      update(link.matches('.aung-apply') ? [link] : ready(form));
    });
    // A label with help shows and hides it, as Unraid's own labels do: by click, or by Enter or Space once per press as a button takes them (Tab.php)
    const help = label => $(label.parentElement.querySelector('blockquote')).toggle('slow');
    form.addEventListener('click', event => {
      const label = event.target.closest('.aung-help');
      if (label) help(label);
    });
    // A card's popup opens above it when the room below is short and above is more (Unraid's fixed footer counted): the sheet's .aung-up
    const place = event => {
      const li = event.target.closest('.aung-open, .aung-flag')?.closest('li');
      if (!li) return;
      const box = li.getBoundingClientRect();
      const below = window.innerHeight - (document.getElementById('footer')?.offsetHeight ?? 0) - box.bottom;
      // The popup being opened is laid out already, so this is its real height: a long description takes it past 380
      const room = Math.max(380, li.querySelector('.aung-pop').offsetHeight + 10);
      li.classList.toggle('aung-up', below < room && box.top > below);
    };
    form.addEventListener('mouseover', place);
    form.addEventListener('focusin', place);
    form.addEventListener('keydown', event => {
      const label = event.target.closest('.aung-help');
      if (!label || (event.key !== 'Enter' && event.key !== ' ')) return;
      event.preventDefault();
      if (!event.repeat) help(label);
    });
    show(form);
  }
  state();
})();
