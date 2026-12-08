/**
 * Tab NOW trong popover của Dev Tools (devtools/ ở gốc repo): cùng nội dung với popover
 * thanh menu cũ, bày lại cho một khung RỘNG 824×600 thay vì một cột 360pt.
 *
 * Vì sao là một view riêng chứ không phải `popoverView` với `width: 824`: ở 360pt mọi thứ
 * phải xếp dọc và giấu sau hai tab (Việc / Token), vì cửa sổ ấy mở ra để liếc. Ở 824pt thì
 * cả hai tab đứng được cạnh nhau, và một cái tab giấu nửa số liệu khi chỗ còn thừa là bắt
 * người đọc bấm cho một thứ đáng ra đã hiện sẵn.
 *
 * Mọi luật vẫn ở chỗ cũ: thanh hạn mức, màu bỏ phí, câu quản gia đều gọi thẳng các hàm của
 * `menubar-view.js` và `quota.js`. File này chỉ quyết BỐ CỤC.
 */
import { html, ago } from './dom.js';
import { t } from './i18n.js';
import { phaseOf } from './petmath.js';
import { lifeClock } from './pet.js';
import { briefing, toolWindows } from './butler.js';
import { stripRows } from './quota.js';
import { scene, saying, quotaNote, agentBlock, WORK_TONE } from './menubar-view.js';

/** Bề rộng cột trái: đúng khổ mà khung cảnh quản gia và thanh hạn mức được vẽ cho (360pt trừ lề thẻ). */
const SIDE_W = 330;

/** Tiêu đề thẻ viết hoa kiểu câu: vài nhãn mượn của popover cũ viết thường ("hạn mức Claude"). */
const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1);

function card(title, body, { count, cls = '', tools = '' } = {}) {
  return html`<section class="dt-card ${cls}">
    <h2 class="dt-h">${cap(title)}${count ? html`<span class="dt-count">${count}</span>` : ''}${tools}</h2>
    ${body}
  </section>`;
}

/**
 * Link mở một phiên Claude Code NHÁP trong app Claude, ở đúng thư mục và có sẵn câu lệnh.
 * Nháp chứ không chạy: người dùng đọc lại rồi tự bấm gửi, nên một nút bấm nhầm không làm
 * gì cả. (Route của app Claude: `claude://code/new?q=…&folder=…`.)
 */
export function claudeNew(cwd, q) {
  const p = new URLSearchParams();
  if (q) p.set('q', q);
  if (cwd) p.set('folder', cwd);
  return `claude://code/new?${p}`;
}

/** Mở lại đúng phiên đang có trong app Claude (`ccdId` = `local_…`). */
export const claudeSession = (ccdId) => `claude://code/continue?session=${encodeURIComponent(ccdId)}`;

/** Khoá nhận diện một việc: đổi chữ (việc khác, số khác) là một việc mới. */
export const leadId = (w) => w.id ?? `${w.key}:${w.text}`;

/**
 * Việc thành HÀNH ĐỘNG: mỗi loại một nút chính làm được ngay, đọc thôi không đủ.
 * `go` = link mở Claude; `copy` = chép vào clipboard; `answer` = ô trả lời quyết định.
 */
export function leadActions(w) {
  const a = w.action ?? {};
  switch (w.key) {
    case 'hot':
    case 'soon':
      return w.subject?.id
        ? { answer: { id: w.subject.id, cwd: w.cwd } }
        : { main: { label: t('dt.discuss'), go: claudeNew(w.cwd, w.subject?.question || w.subject?.title) } };
    case 'stale':
      return { main: { label: t('dt.update', { name: w.place }), go: claudeNew(w.cwd, '/now update') } };
    case 'tmp':
      return {
        main: { label: t('dt.moveWt'), go: claudeNew(w.cwd, t('dt.moveWtPrompt', { path: w.worktree })) },
        alt: { label: t('dt.copyCmd'), copy: a.copy },
      };
    case 'nudge':
      return { main: { label: t('dt.copyMsg'), copy: a.copy } };
    case 'lead':
      return { main: { label: t('dt.resume', { name: w.place }), go: claudeNew(w.cwd, a.copy) } };
    case 'wait':
      return w.sess.ccdId
        ? { main: { label: t('dt.openSess'), go: claudeSession(w.sess.ccdId) } }
        : { main: { label: t('dt.copyResume'), copy: w.sess.resumeCmd } };
    default:
      return { main: { label: t('dt.makeBoard'), go: claudeNew(null, '/now update') } };
  }
}

function actBtn(x, cls, key) {
  return x.go
    ? html`<button type="button" class="${cls}" data-go="${x.go}" data-lead="${key}">${x.label}</button>`
    : html`<button type="button" class="${cls}" data-copy="${x.copy}" data-lead="${key}">${x.label}</button>`;
}

function answerForm(w, ans, ui) {
  const d = w.subject ?? {};
  const q = d.question || '';
  const discuss = claudeNew(ans.cwd, t('dt.discussPrompt', { id: ans.id, question: q || d.title || '' }));
  return html`<div class="dt-dec">
      ${d.title ? html`<p class="dt-dec-t">${d.title}</p>` : ''}
      ${q ? html`<p class="dt-dec-q">${q}</p>` : ''}
      ${d.blocks ? html`<p class="dt-dec-b"><b>${t('dt.blocks')}:</b> ${d.blocks}</p>` : ''}
    </div>
    <form class="dt-answer" data-decide="${ans.id}" data-cwd="${ans.cwd ?? ''}" data-lead="${leadId(w)}">
      <textarea class="dt-in" name="answer" rows="2" autocomplete="off" title="${t('dt.enterHint')}"
        placeholder="${t('dt.answerPh')}" aria-label="${t('dt.answerAria', { id: ans.id })}">${ui.draft ?? ''}</textarea>
      <div class="dt-acts">
        <button type="submit" class="dt-go"${(ui.draft ?? '').trim() ? '' : ' disabled'}>${t('dt.decide')}</button>
        <button type="button" class="dt-btn dt-alt" data-go="${discuss}">${t('dt.discuss')}</button>
      </div>
    </form>`;
}

/**
 * Khung lớn (cột phải) là màn làm việc chính: hạn mức hay việc tiếp theo. Thẻ còn lại đứng
 * nhỏ dưới quản gia, kèm nút ⤢ đưa nó sang khung lớn — hai thẻ đổi chỗ cho nhau.
 */
const MAIN_OF = { quota: 'task', task: 'quota' };

function swapBtn(to) {
  const label = t(to === 'task' ? 'dt.growTask' : 'dt.growQuota');
  return html`<button type="button" class="dt-icon dt-swap" data-main="${to}" aria-label="${label}" title="${label}">⤢</button>`;
}

/** Thẻ việc: MỘT việc mỗi lần, kèm nút làm luôn; "›" sang việc kế. */
function taskCard(leads, ui, swap) {
  const all = leads.filter((w) => !ui.done?.has(leadId(w)));
  const tail = swap ? swapBtn('task') : '';
  if (!all.length) {
    return card(t('dt.next'), html`<p class="dt-none">${t('dt.allDone')}</p>`, {
      cls: 'dt-fill', tools: tail ? html`<span class="dt-tools">${tail}</span>` : '',
    });
  }
  const i = ((ui.idx ?? 0) % all.length + all.length) % all.length;
  const w = all[i];
  const key = leadId(w);
  const acts = leadActions(w);
  const flash = ui.flash?.lead === key ? ui.flash.text : '';
  const pager = all.length > 1
    ? html`<span class="dt-pager-n">${i + 1}/${all.length}</span>
        <button type="button" class="dt-icon" data-step="1" aria-label="${t('dt.skip')}" title="${t('dt.skip')}">›</button>`
    : '';
  const tools = pager || tail ? html`<span class="dt-tools">${pager}${tail}</span>` : '';
  return html`<section class="dt-card dt-fill dt-task tone-${WORK_TONE[w.tone] ?? 'later'}">
    <h2 class="dt-h">${t('dt.next')}${tools}</h2>
    <p class="dt-task-t"><i class="dt-dot" aria-hidden="true"></i><span>${w.text}</span></p>
    ${acts.answer
      ? answerForm(w, acts.answer, ui)
      : html`${w.why ? html`<p class="dt-why">${w.why}</p>` : ''}
        <div class="dt-acts">
          ${actBtn(acts.main, 'dt-go', key)}
          ${acts.alt ? actBtn(acts.alt, 'dt-btn dt-alt', key) : ''}
        </div>`}
    <p class="dt-flash" role="status">${flash}</p>
  </section>`;
}

/**
 * Phiên Claude đang chờ bạn trả lời, dưới dạng việc: cũng là một thứ cần bạn, nên đứng
 * chung hàng với các việc khác thay vì chiếm một thẻ riêng. Mới chờ đứng trước.
 */
function waitingLeads(s) {
  return (s?.sessions ?? [])
    .filter((x) => !x.sleeping && x.status !== 'busy')
    .sort((a, b) => (a.humanIdleMs ?? a.idleMs ?? 0) - (b.humanIdleMs ?? b.idleMs ?? 0))
    .map((x) => ({
      id: `wait:${x.id}`,
      key: 'wait',
      tone: 'warn',
      text: t('dt.sessWait', { title: x.title || x.name || x.short, ago: ago(x.humanIdleMs ?? x.idleMs) }),
      why: x.folder,
      sess: x,
    }));
}

/** Việc nóng (quyết định chặn tay) trước, rồi phiên đang chờ, rồi phần còn lại. */
function allLeads(b, s) {
  const works = b.works ?? [];
  const hot = works.filter((w) => w.key === 'hot');
  return [...hot, ...waitingLeads(s), ...works.filter((w) => w.key !== 'hot')];
}

export function devtoolsView(s, opts = {}) {
  const o = { tall: true, inline: false, est: 'mid', ...opts };
  const ui = o.ui ?? {};
  const b = briefing(s, { greet: false });
  const st = s?.stats ?? {};
  const phase = phaseOf(new Date().getHours());
  const claude = stripRows(b.quota.rows);
  const ext = toolWindows(s);
  const cursor = ext.filter((r) => r.key === 'cursor');
  const ag = ext.filter((r) => r.key.startsWith('ag-'));

  const mainKey = ui.main === 'task' ? 'task' : 'quota';
  const quotaCard = (swap) => card(
    t('dt.quota'),
    html`<div class="mb-wrap dt-flat dt-quota">
      ${agentBlock('Claude', claude, o)}
      ${quotaNote(s?.quota)}
      ${cursor.length ? agentBlock('Cursor', cursor, o) : ''}
      ${ag.length ? agentBlock('Antigravity', ag, o) : ''}
    </div>`,
    { cls: 'dt-fill', tools: swap ? html`<span class="dt-tools">${swapBtn('quota')}</span>` : '' },
  );
  const leads = allLeads(b, s);
  const cardOf = (k, swap) => (k === 'task' ? taskCard(leads, ui, swap) : quotaCard(swap));
  const main = cardOf(mainKey, false);
  const side = cardOf(MAIN_OF[mainKey], true);

  return html`<div class="dt">
    <header class="dt-top">
      <h1 class="dt-title"><span class="dt-mark" aria-hidden="true">◈</span>NOW</h1>
      <span class="dt-meta">
        ${st.awake ? html`${t('mb.awake', { n: st.awake })} · ` : ''}${t('mb.scan', { ago: ago(Date.now() - (s?.generatedAt ?? Date.now())) })}
      </span>
      <a class="dt-btn" href="now://open">${t('mb.open')}<span aria-hidden="true">↗</span></a>
    </header>

    <div class="dt-grid">
      <div class="dt-col" style="--mb-w:${SIDE_W}px">
        <section class="dt-card dt-hero mb-wrap sky-${phase}" style="${lifeClock()}">
          ${scene(b, phase, o.pet, o.bump, false)}
          ${saying(b)}
        </section>
        ${side}
      </div>

      <div class="dt-col">
        ${main}
      </div>
    </div>
  </div>`;
}

