// The Log tab's script: while a run goes, each area asks Log.php again every few seconds, and stops once its run has ended.
(() => {
  const EVERY = 3000;
  const NO_ANSWER = 'Asking the server for the log failed: asking again.';

  for (const section of document.querySelectorAll('section.aung-log[data-running]')) {
    const said = section.querySelector('p');
    const lines = section.querySelector('pre');
    const ask = () => $.getJSON('/plugins/auto.update.ng/include/Log.php', {area: section.dataset.area})
      .done(log => {
        // Follows the end while the reader is there
        const end = lines.scrollTop + lines.clientHeight >= lines.scrollHeight - 2;
        said.textContent = log.said;
        lines.textContent = log.lines.join('\n');
        if (end) lines.scrollTop = lines.scrollHeight;
        if (log.running) setTimeout(ask, EVERY);
      })
      .fail(() => failed());
    // The lines shown stay: only the words above them say that the answer failed
    const failed = () => {
      said.textContent = NO_ANSWER;
      setTimeout(ask, EVERY);
    };
    setTimeout(ask, EVERY);
  }
})();
