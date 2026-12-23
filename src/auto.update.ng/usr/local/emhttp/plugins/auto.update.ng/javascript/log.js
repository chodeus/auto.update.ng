// The Log tab's script: each area asks Log.php again, every 3 seconds while a run goes and every 10 seconds while none does.
(() => {
  const RUNNING = 3000, IDLE = 10000;
  const NO_ANSWER = 'Asking the server for the log failed: asking again.';

  /** Keeps a section on its area's log (data-now: on the run the page started, until it ends), asking first after wait milliseconds. settings.js uses it for the window of an update */
  function follow(section, wait) {
    const said = section.querySelector('p');
    const lines = section.querySelector('pre');
    const now = 'now' in section.dataset;
    let every = section.hasAttribute('data-running') ? RUNNING : IDLE;
    const ask = () => $.getJSON('/plugins/auto.update.ng/include/Log.php', {area: section.dataset.area, now: now ? 1 : 0})
      .done(log => {
        // Follows the end while the reader is there
        const end = lines.scrollTop + lines.clientHeight >= lines.scrollHeight - 2;
        said.textContent = log.said;
        lines.textContent = log.lines.join('\n');
        if (end) lines.scrollTop = lines.scrollHeight;
        every = log.running ? RUNNING : IDLE;
        // An update's window stays on its own run: one that starts later is another's
        if (log.running || !now) setTimeout(ask, every);
      })
      // The lines shown stay: only the words above them say that the answer failed
      .fail(() => {
        said.textContent = NO_ANSWER;
        setTimeout(ask, every);
      });
    setTimeout(ask, wait ?? every);
  }
  window.aungFollow = follow;

  for (const section of document.querySelectorAll('section.aung-log')) follow(section);
})();
