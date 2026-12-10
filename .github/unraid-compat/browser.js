// browser.js <url> <steps>: the page as a browser loads it, with the page's own scripts (jsdom); then <steps>, the body of
// an async function that has the names below, and whose answer is printed. A reload is counted, not done: jsdom does not navigate.
const { JSDOM, VirtualConsole } = require('jsdom');
const [url, steps] = process.argv.slice(2);
let reloads = 0;
const virtualConsole = new VirtualConsole().on('jsdomError', error => {
  if (error.message.startsWith('Not implemented: navigation')) reloads++;
  else if (error.message.startsWith('Uncaught')) console.error(error.message);
});
JSDOM.fromURL(url, { runScripts: 'dangerously', resources: 'usable', virtualConsole }).then(async ({ window }) => {
  const document = window.document;
  if (document.readyState !== 'complete') await new Promise(done => window.addEventListener('load', done));
  const [d, p] = ['docker', 'plugins'].map(area => document.querySelector(`form[data-area=${area}]`));
  const values = inputs => inputs.map(input => input.value).join('|');
  const names = {
    window, d, p,
    // The user picks or types a value in the control of that name, types in the filter, or clicks a switch or Apply
    set: (form, name, value) => names.type(form.elements[name], value),
    type: (input, value) => { input.value = value; for (const type of ['input', 'change']) input.dispatchEvent(new window.Event(type, { bubbles: true })); },
    find: (form, text) => names.type(form.querySelector('.aung-filter'), text),
    flip: (form, value) => [...form.querySelectorAll('[role=switch][name=selected]')].find(input => input.value === value).click(),
    press: form => form.elements.apply.click(),
    // The labels of the rows a tab shows, then the first word of each help text it holds back
    rows: form => [...form.querySelectorAll('dt')].filter(label => !label.hidden && label.textContent.trim()).map(label => label.textContent.replace(':', '')).join('|')
      + [...form.querySelectorAll('blockquote[hidden]')].map(help => ' -' + help.textContent.trim().split(' ')[0]).join(''),
    // A tab's list: its count, the switches that are on and the ones that are locked
    list: form => {
      const switches = [...form.querySelectorAll('[role=switch][name=selected]')];
      return [form.querySelector('.aung-count').textContent, 'on ' + values(switches.filter(input => input.checked)), 'locked ' + values(switches.filter(input => input.disabled))].join(' / ');
    },
    // The rows of a tab's list that the filter leaves, and the list's line for no match when it shows
    shown: form => {
      const none = form.querySelector('.aung-none');
      return values([...form.querySelectorAll('li:not([hidden]) [name=selected]')]) + (none.hidden ? '' : ` (${none.textContent})`);
    },
    // Each tab's Apply, on or off, with what the tab says beside it; ! when that is in red
    apply: () => [d, p].map(form => {
      const status = form.querySelector('.aung-status');
      return (form.elements.apply.disabled ? 'off' : 'on') + (status.textContent ? ` "${status.textContent}"` : '') + (status.classList.contains('red-text') ? '!' : '');
    }).join(' | '),
    reloads: () => reloads,
    // Waits for the page to reload or to say something in red: the two ends of a save
    answered: async () => {
      for (let tries = 0; tries < 250 && !reloads && !document.querySelector('.aung-status.red-text'); tries++) await new Promise(done => setTimeout(done, 20));
    },
  };
  const AsyncFunction = (async () => {}).constructor;
  console.log(await new AsyncFunction(...Object.keys(names), steps)(...Object.values(names)));
  process.exit(0);
}).catch(error => { console.error(error); process.exit(1); });
