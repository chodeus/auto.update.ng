// The settings page's script. Both settings tabs are one page and one save: it loads after both forms, from the Docker tab (AutoUpdateNGDocker.page).
(() => {
  const UNCONFIRMED = 'The save was not confirmed. Reload the page to see what is saved.';
  // The schedules that use each row, by the name of a control in the row
  const ROWS = {weekday: ['weekly'], day: ['monthly'], hour: ['daily', 'weekly', 'monthly'], cron: ['custom']};
  const forms = [...document.querySelectorAll('form.aung')];
  const switches = form => [...form.querySelectorAll('input[role=switch][name=selected]')];
  const can = sw => !sw.closest('li').classList.contains('aung-not');
  // The Docker tab: each policy's row, and what names a container's policy: its card's select, or a hidden input for one with no card (Choices::html())
  const policyRows = form => [...form.querySelectorAll('.aung-policies > ul > li')];
  const choices = form => [...form.querySelectorAll('[name=policy]')];
  const field = (row, name) => row.querySelector(`[name=policy-${name}]`);
  // Only the Docker tab has the policies, and they count and show only there where Update is Policies
  const byPolicy = form => form.elements.mode.value === 'policies';
  const plain = text => text.trim().replace(/\s+/g, ' ');

  /** The policies as the rows have them. No number of days is NaN, as in settings() */
  function policies(form) {
    return policyRows(form).map(row => ({id: row.dataset.id, name: plain(field(row, 'name').value), action: field(row, 'action').value, days: field(row, 'days').valueAsNumber}));
  }

  /** The policies, the default one and the containers' own, as Settings::save takes them */
  function policySettings(form) {
    const assigned = Object.fromEntries(choices(form).filter(c => c.value !== '').map(c => [c.dataset.name, c.value]));
    return {policies: policies(form), default: form.elements.default.value, assigned};
  }
  // As the page loaded
  const savedPolicies = new Map(forms.filter(form => form.elements.default).map(form => [form, policySettings(form)]));

  /** One tab's settings as Settings::save takes them */
  function settings(form) {
    const f = form.elements;
    const out = {schedule: f.schedule.value, mode: f.mode.value, notify: f.notify.checked};
    for (const name of ['hour', 'minute', 'weekday', 'day']) out[name] = Number(f[name].value);
    // A line typed under another schedule is not on the page: the saved one stays
    out.cron = out.schedule === 'custom' ? f.cron.value.trim().replace(/\s+/g, ' ') : f.cron.defaultValue;
    // No number is NaN, which goes as null: the server refuses it
    if (f.delay) out.delay = f.delay.valueAsNumber;
    // So do the policies: changes to them are not on the page under All or Selected
    if (f.default) Object.assign(out, byPolicy(form) ? policySettings(form) : savedPolicies.get(form));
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

  /** The count's words, by the mode: none when the list could not be read */
  function showCount(form, many) {
    const count = form.querySelector('.aung-count');
    if (count) count.textContent = count.dataset[form.elements.mode.value].replace('%d', many);
  }

  /** The switches by the rule of Choices::row(), and the count. Under Policies showPolicies() sets both */
  function showSwitches(form) {
    for (const sw of switches(form)) sw.closest('label').hidden = byPolicy(form);
    if (byPolicy(form)) return;
    const every = form.elements.mode.value === 'all';
    for (const sw of switches(form)) {
      const chosen = sw.hasAttribute('data-chosen');
      sw.checked = every ? can(sw) : chosen;
      sw.disabled = every || !(can(sw) || chosen);
    }
    showCount(form, switches(form).filter(sw => sw.checked && can(sw)).length);
  }

  /** The select's options, one for each policy, with the value it has. $default: the name '' stands for, on a card */
  function fill(select, list, byDefault) {
    const {value} = select;
    const options = list.map(({id, name}) => new Option(name || 'Unnamed policy', id));
    if (byDefault !== undefined) options.unshift(new Option(`Default: ${byDefault || 'Unnamed policy'}`, ''));
    if (value !== '' && !list.some(({id}) => id === value)) options.splice(1, 0, new Option('Missing policy', value));
    // Untouched while nothing changed: an open list must not close
    const text = all => [...all].map(o => `${o.value} ${o.text}`).join('\n');
    if (text(options) === text(select.options)) return;
    select.replaceChildren(...options);
    select.value = value;
  }

  /** Why a policy cannot be saved, by the rules of Settings::policies(): [the field, the words], or null */
  function fault(row, list) {
    const {id, name, days} = list.find(p => p.id === row.dataset.id);
    if (name === '') return ['name', 'Give the policy a name.'];
    if (list.some(p => p.id !== id && p.name.toLowerCase() === name.toLowerCase())) return ['name', 'Another policy has this name.'];
    const {max} = field(row, 'days');
    return Number.isInteger(days) && days >= 0 && days <= Number(max) ? null : ['days', `The wait is a whole number of days, from 0 to ${max}.`];
  }

  /** The policies' rows, the selects that name one, and the cards and count that follow from them */
  function showPolicies(form) {
    if (!form.elements.default) return;
    const on = byPolicy(form);
    for (const part of [form.elements.default.closest('.aung-row'), form.querySelector('.aung-policies'), ...form.querySelectorAll('.aung-policy')]) part.hidden = !on;
    if (!on) return;
    // One no run can update has no choice of a policy, and stays off
    for (const sw of switches(form)) sw.checked = !(sw.disabled = true);
    const list = policies(form);
    fill(form.elements.default, list);
    const byDefault = list.find(p => p.id === form.elements.default.value);
    const used = {};
    let automatic = 0;
    for (const choice of choices(form)) {
      if (choice.type !== 'hidden') fill(choice, list, byDefault.name);
      const id = choice.value || byDefault.id;
      used[id] = (used[id] ?? 0) + 1;
      const li = choice.closest('li');
      if (!li || !can(choice)) continue;
      const action = list.find(p => p.id === id)?.action ?? 'never';
      // Its switch does not show: the card's looks and Update all go by it
      li.querySelector('[role=switch]').checked = action !== 'never';
      if (action === 'auto') automatic++;
    }
    showCount(form, automatic);
    for (const row of policyRows(form)) {
      const {id} = row.dataset;
      row.querySelector('.aung-badge').hidden = id !== byDefault.id;
      row.querySelector('.aung-used').textContent = containers(used[id] ?? 0);
      const remove = row.querySelector('.aung-delete');
      remove.disabled = list.length === 1;
      remove.setAttribute('aria-label', `Delete policy ${field(row, 'name').value}`);
      const [wrong, why] = fault(row, list) ?? [];
      // A wrong number stays in sight: it holds Apply
      field(row, 'days').closest('label').hidden = field(row, 'action').value === 'never' && wrong !== 'days';
      const said = row.querySelector('.aung-invalid');
      said.hidden = !why;
      said.textContent = why ?? '';
      said.id = `aung-invalid-${id}`;
      for (const name of ['name', 'days']) {
        const values = {'aria-invalid': 'true', 'aria-describedby': said.id};
        for (const [key, value] of Object.entries(values)) wrong === name ? field(row, name).setAttribute(key, value) : field(row, name).removeAttribute(key);
      }
    }
  }
  const containers = n => n === 1 ? '1 container' : `${n} containers`;

  /** The first time Policies is chosen, the policies start as what the mode before it does: All is Automatic for every container, Selected is Automatic for the selected and Off for the rest. Ends with the first change to them */
  function startPolicies(form, before) {
    form.elements.default.value = before === 'all' ? 'auto' : 'off';
    const chosen = before === 'all' ? [] : [...form.querySelectorAll('[name=selected]')].filter(i => i.type === 'hidden' || i.hasAttribute('data-chosen')).map(i => i.value);
    for (const choice of choices(form)) choice.type === 'hidden' ? choice.remove() : choice.value = '';
    for (const name of chosen) {
      let choice = choices(form).find(c => c.dataset.name === name);
      if (!choice) {
        // A container with no card, or with no choice on it: kept as Choices::html() keeps one
        choice = Object.assign(document.createElement('input'), {type: 'hidden', name: 'policy'});
        choice.dataset.name = name;
        form.querySelector('.aung-choices').append(choice);
      }
      choice.value = 'auto';
    }
  }

  /** A new policy with an id no other has, and its name to type */
  function addPolicy(form) {
    const row = form.querySelector('.aung-policies template').content.firstElementChild.cloneNode(true);
    const ids = policyRows(form).map(other => other.dataset.id);
    let n = Date.now();
    while (ids.includes(`p${n.toString(36)}`)) n++;
    row.dataset.id = `p${n.toString(36)}`;
    form.querySelector('.aung-policies > ul').append(row);
    changed(form);
    field(row, 'name').focus();
  }

  /** Takes a policy out. One that is the default, or that a container has, asks first which one takes its place */
  function removePolicy(form, row) {
    const {id} = row.dataset;
    const byDefault = form.elements.default.value === id;
    const own = choices(form).filter(choice => choice.value === id);
    const drop = to => {
      for (const choice of own) choice.value = to;
      if (byDefault) form.elements.default.value = to;
      row.remove();
      changed(form);
      form.querySelector('.aung-add').focus();
    };
    if (!byDefault && !own.length) return drop('');
    const dialog = form.querySelector('.aung-move');
    const select = dialog.querySelector('select');
    const name = plain(field(row, 'name').value) || 'Unnamed policy';
    const uses = [byDefault ? 'is the default policy' : '', own.length ? `was chosen for ${containers(own.length)}` : ''].filter(use => use).join(' and ');
    dialog.querySelector('h4').textContent = `${name} ${uses}. Which policy takes its place?`;
    select.replaceChildren(...policies(form).filter(p => p.id !== id).map(p => new Option(p.name || 'Unnamed policy', p.id)));
    dialog.querySelector('.aung-move-yes').onclick = () => { dialog.close(); drop(select.value); };
    dialog.querySelector('.aung-move-no').onclick = () => dialog.close();
    dialog.showModal();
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
  const show = form => { showRows(form); showSwitches(form); showPolicies(form); showFilter(form); showUpdateAll(form); };

  // What the page held as it loaded, or null while what the file holds is not known: the defaults shown (Page::problem()), a save unconfirmed.
  // Read from the live controls: the form's autocomplete=off (Tab.php) keeps a browser from refilling unsaved values on Back or reload
  let loaded = document.querySelector('form.aung [data-defaults]') ? null : all();
  /** Apply is on in both tabs while the page differs from what it loaded; problem is what a failed save answered */
  function state(problem = '') {
    const unsaved = all() !== loaded;
    // The server would refuse it: its row says why
    const wrong = document.querySelector('.aung-policies:not([hidden]) [aria-invalid]') !== null;
    for (const form of forms) {
      form.elements.apply.disabled = !unsaved || wrong;
      const status = form.querySelector('.aung-status');
      status.textContent = problem || (wrong ? 'A policy needs a change first' : unsaved ? 'Unsaved changes' : 'No changes');
      status.classList.toggle('red-text', problem !== '');
    }
  }

  /** After a change that no field of the form made */
  function changed(form) {
    form.querySelector('.aung-policies').removeAttribute('data-fresh');
    show(form);
    state();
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
    let before = form.elements.mode.value;
    for (const type of ['input', 'change']) {
      form.addEventListener(type, event => {
        if (event.target.name === 'mode') {
          if (!byPolicy(form)) before = form.elements.mode.value;
          else if (form.querySelector('.aung-policies[data-fresh]')) startPolicies(form, before);
        } else if (event.target.matches('[name=default], [name^=policy]')) form.querySelector('.aung-policies').removeAttribute('data-fresh');
        if (event.target.name === 'selected') event.target.toggleAttribute('data-chosen', event.target.checked);
        show(form);
        // The view and the filter are no settings: why a save was refused stays
        if (!event.target.matches('.lock')) state();
      });
    }
    form.elements.apply.addEventListener('click', save);
    form.querySelector('.aung-add')?.addEventListener('click', () => addPolicy(form));
    form.addEventListener('click', event => {
      const remove = event.target.closest('.aung-delete');
      if (remove) return removePolicy(form, remove.closest('li'));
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
      li.classList.toggle('aung-up', below < 380 && box.top > below);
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
