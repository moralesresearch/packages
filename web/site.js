// SPDX-License-Identifier: CDDL-1.0 - Copyright 2026 Abdon Morales
// Search and section buttons on the list, and the Copy buttons.
const q = document.getElementById('q'), rows = [...document.querySelectorAll('#rows tr')];
let section = '';
function show() {
  const words = q.value.toLowerCase().split(/\s+/).filter(Boolean);
  let n = 0;
  for (const r of rows) {
    const t = r.cells[0].textContent.toLowerCase();
    r.hidden = !((!section || r.dataset.section === section) && words.every(w => t.includes(w)));
    n += !r.hidden;
  }
  document.getElementById('none').hidden = n > 0;
}
if (q) {
  q.addEventListener('input', show);
  for (const b of document.querySelectorAll('[data-section][aria-pressed]')) b.addEventListener('click', () => {
    section = b.dataset.section;
    document.querySelectorAll('[data-section][aria-pressed]').forEach(x => x.setAttribute('aria-pressed', x === b));
    show();
  });
  show();
}
for (const b of document.querySelectorAll('[data-copy]')) if (navigator.clipboard) {
  b.hidden = false;
  b.addEventListener('click', () => navigator.clipboard.writeText(b.previousElementSibling.textContent).then(() => {
    b.textContent = 'Copied'; setTimeout(() => b.textContent = 'Copy', 1500);
  }));
}
