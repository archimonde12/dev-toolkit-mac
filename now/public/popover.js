// Tab NOW của popover Dev Tools. Cùng khung với menubar.js (nạp state, nạp sổ quản gia,
// bấm nút nghỉ), chỉ khác hàm vẽ: devtoolsView bày cho khung 824×600.
import { mount } from './lib/dom.js';
import { devtoolsView, claudeNew } from './lib/devtools-view.js';
import { t } from './lib/i18n.js';
import { errorView } from './lib/menubar-view.js';
import { loadPet as cachedPet, savePet } from './lib/petcache.js';
import { livePet, stampPet } from './lib/petmath.js';

const root = document.getElementById('dt');
const REFRESH_MS = 30_000;

let state = null;
let pet = cachedPet();
let bump = 0;
let painted = false;
let doneTimer = null;
let flashTimer = null;

/**
 * Trạng thái của thẻ việc, giữ qua các lượt vẽ lại:
 * - `idx`: việc đang bày (nút "›" tăng nó);
 * - `draft`: câu trả lời đang gõ, để lượt làm mới 30 giây không xoá mất;
 * - `done`: việc vừa bấm làm. Server chỉ biết việc xong ở lượt quét sau (30–60 giây), nên
 *   ẩn nó tại chỗ để không ai bấm lần hai và chạy hai lần.
 */
const DONE_KEY = 'now.dt.done';
const DONE_MS = 15 * 60_000;

/** Popover đóng là trang bị tháo (about:blank), nên `done` phải sống qua lần mở sau. */
function loadDone() {
  try {
    const saved = JSON.parse(localStorage.getItem(DONE_KEY) ?? '{}');
    return new Map(Object.entries(saved).filter(([, at]) => Date.now() - at < DONE_MS));
  } catch {
    return new Map();
  }
}

/** Thẻ nào đang ở khung lớn bên phải: 'quota' (mặc định) hay 'task'. Nhớ qua các lần mở. */
const MAIN_KEY = 'now.dt.main';
function loadMain() {
  try {
    return localStorage.getItem(MAIN_KEY) === 'task' ? 'task' : 'quota';
  } catch {
    return 'quota';
  }
}

const ui = { idx: 0, draft: '', done: loadDone(), flash: null, main: loadMain() };

/** Thẻ còn nội dung bên dưới chỗ đang thấy thì mép dưới mờ dần (.more trong popover.css). */
function markMore(card) {
  for (const c of card ? [card] : root.querySelectorAll('.dt-fill')) {
    c.classList.toggle('more', c.scrollHeight - c.scrollTop > c.clientHeight + 2);
  }
}

root.addEventListener('scroll', (e) => {
  if (e.target.classList?.contains('dt-fill')) markMore(e.target);
}, true);

const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');
const EASE = 'cubic-bezier(.2,0,0,1)';
const ENTER = 'cubic-bezier(.05,.7,.1,1)';
const cardKey = (c) => (c.classList.contains('dt-task') || c.querySelector('.dt-none') ? 'task' : 'quota');

/**
 * Bấm ⤢: hai thẻ bay chéo đổi chỗ. Chụp khung của từng thẻ trước khi vẽ lại, vẽ lại, rồi cho
 * một bản sao bay từ khung cũ sang khung mới và mờ đi trong lúc thẻ thật hiện dần ở chỗ mới.
 * Không có chuyển động thì người ta không thấy thẻ nào đi đâu, chỉ thấy cả trang nháy.
 */
function swapCards(to) {
  if (reduceMotion.matches) {
    ui.main = to;
    return render();
  }
  const old = new Map();
  for (const c of root.querySelectorAll('.dt-col > .dt-fill')) {
    const r = c.getBoundingClientRect();
    const g = c.cloneNode(true);
    g.classList.add('dt-ghost');
    g.removeAttribute('id');
    Object.assign(g.style, { left: `${r.left}px`, top: `${r.top}px`, width: `${r.width}px`, height: `${r.height}px` });
    old.set(cardKey(c), { r, g });
  }
  ui.main = to;
  render();
  for (const c of root.querySelectorAll('.dt-col > .dt-fill')) {
    const o = old.get(cardKey(c));
    if (!o) continue;
    const n = c.getBoundingClientRect();
    const dx = n.left - o.r.left;
    const dy = n.top - o.r.top;
    root.append(o.g);
    o.g.animate(
      [
        { transform: 'none', opacity: 1 },
        { transform: `translate(${dx}px, ${dy}px) scale(${n.width / o.r.width}, ${n.height / o.r.height})`, opacity: 0 },
      ],
      { duration: 320, easing: EASE },
    ).finished.then(() => o.g.remove(), () => o.g.remove());
    c.animate(
      [{ opacity: 0, transform: `translate(${-dx * 0.25}px, ${-dy * 0.25}px)` }, { opacity: 1, transform: 'none' }],
      { duration: 320, delay: 60, easing: ENTER, fill: 'backwards' },
    );
  }
}

function render() {
  const live = livePet(pet);
  const focused = document.activeElement?.classList.contains('dt-in');
  mount(root, devtoolsView(state, { pet: live, bump, ui }));
  if (focused) {
    const inp = root.querySelector('.dt-in');
    inp?.focus();
    inp?.setSelectionRange(inp.value.length, inp.value.length);
  }
  markMore();
  bump = 0;
  painted = true;
  clearTimeout(doneTimer);
  if (live?.doing) doneTimer = setTimeout(render, live.doing.leftMs + 80);
}

async function loadPet() {
  try {
    const res = await fetch('/api/pet');
    if (!res.ok) return;
    const fresh = (await res.json()).pet ?? null;
    if (!fresh) return;
    if (painted && pet && fresh.coins - pet.coins >= 0.005) bump = fresh.coins - pet.coins;
    pet = stampPet(fresh);
    savePet(pet);
    if (state) render();
  } catch {
    /* không có sổ thì khung cảnh vẫn vẽ được */
  }
}

async function startMove(kind) {
  try {
    const res = await fetch('/api/pet', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ action: 'break', kind }),
    });
    if (!res.ok) return;
    const fresh = (await res.json()).pet ?? null;
    if (!fresh) return;
    pet = stampPet(fresh);
    savePet(pet);
    render();
  } catch {
    /* không gửi được thì giữ bản đang bày */
  }
}

/**
 * Cửa ra ngoài trang: Dev Tools chặn mọi điều hướng của khung này. `claude://` mở app
 * Claude, `now://copy` chép vào clipboard — trang chạy trên localhost nên không tự với tới
 * clipboard hay app khác được.
 */
const leave = (url) => { location.href = url; };

function flash(lead, text) {
  ui.flash = { lead, text };
  clearTimeout(flashTimer);
  flashTimer = setTimeout(() => { ui.flash = null; if (state) render(); }, 4000);
}

/** Đã mở Claude cho việc này: ẩn nó, sang việc kế. */
function handled(lead) {
  if (!lead) return;
  ui.done.set(lead, Date.now());
  ui.draft = '';
  try {
    localStorage.setItem(DONE_KEY, JSON.stringify(Object.fromEntries(ui.done)));
  } catch {
    /* không lưu được thì chỉ ẩn trong lần mở này */
  }
}

root.addEventListener('click', (e) => {
  const mv = e.target.closest('[data-mb-move]');
  if (mv && state) return startMove(mv.dataset.mbMove);

  const sw = e.target.closest('[data-main]');
  if (sw) {
    try {
      localStorage.setItem(MAIN_KEY, sw.dataset.main);
    } catch {
      /* không lưu được thì chỉ giữ trong lần mở này */
    }
    return swapCards(sw.dataset.main);
  }

  const step = e.target.closest('[data-step]');
  if (step) {
    ui.idx += Number(step.dataset.step);
    ui.draft = '';
    return render();
  }

  const go = e.target.closest('[data-go]');
  if (go) {
    handled(go.dataset.lead);
    leave(go.dataset.go);
    return render();
  }

  const cp = e.target.closest('[data-copy]');
  if (cp) {
    leave(`now://copy?${new URLSearchParams({ text: cp.dataset.copy })}`);
    flash(cp.dataset.lead, t('dt.copied'));
    return render();
  }
});

root.addEventListener('input', (e) => {
  if (!e.target.classList.contains('dt-in')) return;
  ui.draft = e.target.value;
  const btn = e.target.form?.querySelector('[type=submit]');
  if (btn) btn.disabled = !ui.draft.trim();
});

// Enter chốt, Shift+Enter xuống dòng. Đang gõ dấu (IME) thì Enter là của bộ gõ, không phải của form.
root.addEventListener('keydown', (e) => {
  if (e.key !== 'Enter' || e.shiftKey || e.isComposing || e.keyCode === 229 || !e.target.classList.contains('dt-in')) return;
  e.preventDefault();
  e.target.form?.requestSubmit();
});

root.addEventListener('submit', (e) => {
  const f = e.target.closest('[data-decide]');
  if (!f) return;
  e.preventDefault();
  const answer = ui.draft.replace(/\s+/g, ' ').trim();
  if (!answer) return;
  handled(f.dataset.lead);
  leave(claudeNew(f.dataset.cwd || null, `chốt ${f.dataset.decide}: ${answer}`));
  render();
});

async function load() {
  let res;
  try {
    res = await fetch('/api/state');
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    state = await res.json();
    render();
  } catch (err) {
    if (!state) mount(root, errorView(err.message, 360));
    return;
  }
  // Bản trong cache đã cũ thì server đang dựng bản mới phía sau: hỏi lại để lấy ngay khi xong.
  if (res.headers.get('x-now-building') !== '1') return;
  try {
    const fresh = await fetch('/api/state?wait=1');
    if (!fresh.ok) return;
    state = await fresh.json();
    render();
  } catch {
    /* bản cũ vẫn đang trên màn hình */
  }
}

load();
loadPet();
setInterval(() => { if (!document.hidden) load(); }, REFRESH_MS);
