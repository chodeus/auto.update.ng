// browser.js <url> <steps> [text...]: the page as a browser loads it, with the page's own scripts (jsdom); then <steps>, the body of
// an async function that has the names below (texts: the texts given), and whose answer is printed. A reload is counted, not done: jsdom does not navigate.
const { JSDOM, VirtualConsole } = require('jsdom');
const [url, steps, ...texts] = process.argv.slice(2);
let reloads = 0;
const asks = [];
const virtualConsole = new VirtualConsole().on('jsdomError', error => {
  if (error.message.startsWith('Not implemented: navigation')) reloads++;
  else if (error.message.startsWith('Uncaught')) console.error(error.message);
});
// Each request the Log tab sends is counted, from before the page's scripts run
const beforeParse = window => {
  const open = window.XMLHttpRequest.prototype.open;
  window.XMLHttpRequest.prototype.open = function (method, target, ...rest) {
    if (String(target).includes('/include/Log.php')) asks.push(String(target));
    return open.call(this, method, target, ...rest);
  };
};
JSDOM.fromURL(url, { runScripts: 'dangerously', resources: 'usable', virtualConsole, beforeParse }).then(async ({ window }) => {
  const document = window.document;
  if (document.readyState !== 'complete') await new Promise(done => window.addEventListener('load', done));
  const [d, p] = ['docker', 'plugins'].map(area => document.querySelector(`form[data-area=${area}]`));
  const values = inputs => inputs.map(input => input.value).join('|');
  const open = help => window.getComputedStyle(help).display !== 'none';
  // Unraid opens and closes help over 0.6 seconds: at once here. The rule is Unraid's own: page_test.sh says why it is given here
  window.$.fx.off = true;
  document.head.insertAdjacentHTML('beforeend', '<style>.inline_help { display: none }</style>');
  const names = {
    window, d, p, texts,
    set: (form, name, value) => {
      const control = form.elements[name];
      // Several controls of one name are buttons to choose from: the user clicks the one with the value
      if (control instanceof window.RadioNodeList) [...control].find(button => button.value === value).click();
      else names.type(control, value);
    },
    type: (input, value) => { input.value = value; for (const type of ['input', 'change']) input.dispatchEvent(new window.Event(type, { bubbles: true })); },
    // As the user types: a browser sends change only once the field is left
    find: (form, text) => {
      const filter = form.querySelector('.aung-filter');
      filter.value = text;
      filter.dispatchEvent(new window.Event('input', { bubbles: true }));
    },
    flip: (form, value) => [...form.querySelectorAll('[role=switch][name=selected]')].find(input => input.value === value).click(),
    // The user picks a policy for a container; '' is the default
    choose: (form, name, id) => names.type([...form.querySelectorAll('select[name=policy]')].find(select => select.dataset.name === name), id),
    // The policies' rows: name, action, days unless they do not show, what uses it, and what is wrong with it
    policies: form => [...form.querySelectorAll('.aung-policies > ul > li')].map(row => {
      const part = name => row.querySelector(`[name=policy-${name}]`), text = name => row.querySelector(`.aung-${name}`);
      return [part('name').value, part('action').value, part('days').closest('label').hidden ? '-' : part('days').value, ...(text('badge').hidden ? [] : ['Default']), text('used').textContent, ...(text('invalid').hidden ? [] : [text('invalid').textContent])].join(' ');
    }).join('|'),
    policy: (form, name) => [...form.querySelectorAll('.aung-policies > ul > li')].find(row => row.querySelector('[name=policy-name]').value === name),
    press: form => form.elements.apply.click(),
    // The labels of the rows a tab shows
    rows: form => [...form.querySelectorAll('.aung-row')].filter(row => !row.closest('[hidden]')).map(row => row.firstElementChild.textContent).join('|'),
    // How many help texts the page shows, in rows it shows; the user clicks a row's label, or presses a key on it (repeat: held):
    // the first sentence of the help the row then shows, and [default] when the page may still act on the key
    helps: () => [...document.querySelectorAll('form.aung blockquote')].filter(help => open(help) && !help.closest('[hidden]')).length,
    help: async (form, label, key, repeat = false) => {
      const help = [...form.querySelectorAll('.aung-row > .aung-help')].find(help => help.textContent === label);
      const left = key ? help.dispatchEvent(new window.KeyboardEvent('keydown', { key, repeat, bubbles: true, cancelable: true })) : (help.click(), false);
      await names.settled();
      const text = help.parentElement.querySelector('blockquote');
      return (open(text) ? text.textContent.split('.')[0] : '') + (left ? ' [default]' : '');
    },
    list: form => {
      if (form.elements.mode.value === 'policies') return [form.querySelector('.aung-count').textContent, ...[...form.querySelectorAll('select[name=policy]')].map(select => `${select.dataset.name} ${select.selectedOptions[0].text}`)].join(' / ');
      const switches = [...form.querySelectorAll('[role=switch][name=selected]')];
      return [form.querySelector('.aung-count').textContent, 'on ' + values(switches.filter(input => input.checked)), 'locked ' + values(switches.filter(input => input.disabled))].join(' / ');
    },
    // The rows of a tab's list that the filter leaves, and the list's line for no match when it shows
    shown: form => {
      const none = form.querySelector('.aung-none');
      return values([...form.querySelectorAll('.aung-choices li:not([hidden]) [name=selected]')]) + (none.hidden ? '' : ` (${none.textContent})`);
    },
    // Each tab's Apply, on or off, with what the tab says beside it; ! when that is in red
    apply: () => [d, p].map(form => {
      const status = form.querySelector('.aung-status');
      return (form.elements.apply.disabled ? 'off' : 'on') + (status.textContent ? ` "${status.textContent}"` : '') + (status.classList.contains('red-text') ? '!' : '');
    }).join(' | '),
    reloads: () => reloads,
    settled: () => new Promise(done => setTimeout(done, 100)),
    pause: ms => new Promise(done => setTimeout(done, ms)),
    // The Log tab: what an area's section says, then its lines with | between them; how many times it asked Log.php for an area
    logged: area => names.log(document.querySelector(`section.aung-log[data-area=${area}]`)),
    log: section => section.querySelector('p').textContent + ' ' + section.querySelector('pre').textContent.split('\n').join('|') + (section.querySelector('pre *') ? ' (MARKUP)' : ''),
    // Unraid's dialog (sweetalert): its title, then its text, or its update log as logged() gives one
    dialog: () => {
      const box = document.querySelector('.sweet-alert');
      const log = box.querySelector('.aung-log');
      return `${box.querySelector('h2').textContent} / ${log ? names.log(log) : box.querySelector('p').textContent}`;
    },
    // Its blue button, which it takes half a second after it opens; then waits up to a minute for the dialog to hold the text
    confirm: async () => {
      const box = document.querySelector('.sweet-alert');
      for (let tries = 0; tries < 100 && !box.classList.contains('visible'); tries++) await names.pause(50);
      box.querySelector('button.confirm').click();
    },
    // A double click on a link: the second click lands beside the dialog that the first one opened
    twice: async link => {
      link.click();
      await names.pause(400);
      document.querySelector('.sweet-overlay').click();
    },
    // sweetalert keeps the text of a dialog it has closed
    showing: () => !document.querySelector('.sweet-alert').classList.contains('hideSweetAlert'),
    told: async text => {
      for (let tries = 0; tries < 600 && !names.dialog().includes(text); tries++) await names.pause(100);
    },
    asked: area => asks.filter(target => target.includes(`area=${area}`)).length,
    // Waits up to 30 seconds for what an area's section says to start with the text
    until: async (area, text) => {
      for (let tries = 0; tries < 300 && !names.logged(area).startsWith(text); tries++) await names.pause(100);
    },
    // Waits for the page to reload or to say something in red: the two ends of a save
    answered: async () => {
      for (let tries = 0; tries < 250 && !reloads && !document.querySelector('.aung-status.red-text'); tries++) await new Promise(done => setTimeout(done, 20));
    },
  };
  const AsyncFunction = (async () => {}).constructor;
  console.log(await new AsyncFunction(...Object.keys(names), steps)(...Object.values(names)));
  process.exit(0);
}).catch(error => { console.error(error); process.exit(1); });
