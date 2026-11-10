import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import {
  credOf, forecastOf, forecastWith, morningLookbackMs, parseApiQuota, parseQuota, retryAfterMs,
} from '../src/collect/quota.js';
import { fileURLToPath } from 'node:url';
import { after } from 'node:test';
import {
  claimDataDir, isPidAlive, isServerProcess, ownerFile, readOwner, warnSharedDataDir,
} from '../src/config.js';

/**
 * Dữ liệu hạn mức khác mọi thứ khác trong dashboard: nó là ẢNH CHỤP, không phải sự
 * thật hiện tại. Ba chỗ sai được là đơn vị của `resets_at`, phân biệt "hơi cũ" với
 * "chết hẳn", và chiều của sai số khi ảnh cũ.
 */

const NOW = Date.parse('2026-07-25T21:00:00+07:00');
const snap = (over = {}) => ({
  at: NOW - 30_000,
  five_hour: { used_percentage: 42.1, resets_at: (NOW + 2 * 3600_000) / 1000 },
  seven_day: { used_percentage: 18.4, resets_at: (NOW + 3 * 86400_000) / 1000 },
  ...over,
});

test('bóc đủ hai cửa sổ và tính phần còn lại', () => {
  const q = parseQuota(snap(), NOW);
  assert.equal(q.ok, true);
  assert.equal(q.fiveHour.used, 42.1);
  assert.equal(q.fiveHour.remaining, 100 - 42.1);
  assert.equal(q.sevenDay.used, 18.4);
});

test('`resets_at` là GIÂY, phải nhân 1000 — quên là mọi mốc rơi về 1970 và luôn "đã qua"', () => {
  const q = parseQuota(snap(), NOW);
  assert.equal(q.fiveHour.resetsAt, NOW + 2 * 3600_000);
  assert.equal(q.fiveHour.resetsInMs, 2 * 3600_000);
  assert.equal(q.fiveHour.expired, false, 'mốc reset còn ở tương lai');
});

test('quá mốc reset thì đánh dấu chết hẳn, khác với chỉ hơi cũ', () => {
  const q = parseQuota(snap({ five_hour: { used_percentage: 90, resets_at: (NOW - 60_000) / 1000 } }), NOW);
  assert.equal(q.fiveHour.expired, true);
  assert.equal(q.sevenDay.expired, false, 'hai cửa sổ độc lập — một cái lăn không kéo cái kia theo');
});

test('ảnh mới thì không gắn cờ cũ', () => {
  const q = parseQuota(snap(), NOW);
  assert.equal(q.stale, false);
  assert.equal(q.conservative, false);
});

test('ảnh cũ được gắn cờ, và cờ nói rõ sai về phía an toàn', () => {
  // Sai số của ảnh cũ chỉ đi một chiều: không dùng Claude thì quota không tăng, mà
  // cửa sổ vẫn trôi nên phần dùng cũ rơi ra ngoài. Số cũ là cận TRÊN.
  const q = parseQuota(snap({ at: NOW - 40 * 60_000 }), NOW);
  assert.equal(q.stale, true);
  assert.equal(q.conservative, true);
  assert.equal(q.ageMs, 40 * 60_000);
});

test('chỉ có khung 5 giờ vẫn dùng được — script ghi null khi API không kèm khung kia', () => {
  const q = parseQuota(snap({ seven_day: null }), NOW);
  assert.equal(q.ok, true);
  assert.equal(q.sevenDay, null);
  assert.equal(q.fiveHour.used, 42.1);
});

test('file có nhưng chưa cửa sổ nào → "đang chờ", KHÔNG phải "hỏng"', () => {
  // Phân biệt này quan trọng: hook chạy trước lượt gọi API đầu tiên là chuyện bình
  // thường, báo "hỏng" ở đó là dọa người dùng đi sửa thứ không sai.
  const q = parseQuota({ at: NOW, five_hour: null, seven_day: null }, NOW);
  assert.equal(q.ok, false);
  assert.equal(q.reason, 'empty');
});

test('file rác trả reason broken chứ không ném', () => {
  assert.equal(parseQuota(null, NOW).reason, 'broken');
  assert.equal(parseQuota({}, NOW).reason, 'broken');
  assert.equal(parseQuota({ five_hour: { used_percentage: 5 } }, NOW).reason, 'broken', 'thiếu `at` thì không biết ảnh cũ hay mới');
});

test('phần trăm ngoài khoảng bị kẹp về 0–100, thanh không tràn ra ngoài khung', () => {
  const q = parseQuota(snap({ five_hour: { used_percentage: 130, resets_at: NOW / 1000 } }), NOW);
  assert.equal(q.fiveHour.used, 100);
  assert.equal(q.fiveHour.remaining, 0);
});

test('thiếu resets_at vẫn đọc được % — chỉ là không đếm ngược được', () => {
  const q = parseQuota(snap({ five_hour: { used_percentage: 12 } }), NOW);
  assert.equal(q.fiveHour.used, 12);
  assert.equal(q.fiveHour.resetsAt, null);
  assert.equal(q.fiveHour.resetsInMs, null);
  assert.equal(q.fiveHour.expired, false, 'không biết mốc reset thì không được kết luận là đã qua');
});

/**
 * Nguồn thứ hai: endpoint. Hình dạng KHÁC HẲN file hook dù cùng nói một chuyện —
 * `utilization` thay cho `used_percentage`, ISO có timezone thay cho epoch giây.
 * Fixture dưới đây chép nguyên văn một phản hồi thật, cắt bớt phần không dùng tới.
 */

const API_NOW = Date.parse('2026-07-25T17:00:00Z');
const FIVE_RESET = '2026-07-25T21:29:59.881673+00:00';
const WEEK_RESET = '2026-07-30T17:59:59.881693+00:00';

const body = (over = {}) => ({
  five_hour: { utilization: 3.0, resets_at: FIVE_RESET, limit_dollars: null },
  seven_day: { utilization: 28.0, resets_at: WEEK_RESET, limit_dollars: null },
  seven_day_opus: null,
  seven_day_sonnet: null,
  limits: [
    { kind: 'session', group: 'session', percent: 3, severity: 'normal', resets_at: FIVE_RESET, scope: null, is_active: false },
    { kind: 'weekly_all', group: 'weekly', percent: 28, severity: 'normal', resets_at: WEEK_RESET, scope: null, is_active: true },
    {
      kind: 'weekly_scoped',
      group: 'weekly',
      percent: 18,
      severity: 'normal',
      resets_at: WEEK_RESET,
      scope: { model: { id: null, display_name: 'Fable' }, surface: null },
      is_active: false,
    },
  ],
  ...over,
});

test('endpoint dùng `utilization`, không phải `used_percentage` — đọc nhầm tên là mất trắng cả hai cửa sổ', () => {
  const q = parseApiQuota(body(), API_NOW, API_NOW);
  assert.equal(q.ok, true);
  assert.equal(q.source, 'api');
  assert.equal(q.fiveHour.used, 3);
  assert.equal(q.sevenDay.used, 28);
  assert.equal(q.sevenDay.remaining, 72);
});

test('`resets_at` của endpoint là chuỗi ISO, không phải epoch giây', () => {
  const q = parseApiQuota(body(), API_NOW, API_NOW);
  assert.equal(q.fiveHour.resetsAt, Date.parse(FIVE_RESET));
  assert.equal(q.fiveHour.resetsInMs, Date.parse(FIVE_RESET) - API_NOW);
  assert.equal(q.fiveHour.expired, false);
});

test('hạn mức tuần theo model được bóc kèm tên model — hook không hề có thứ này', () => {
  const q = parseApiQuota(body(), API_NOW, API_NOW);
  assert.equal(q.scoped.length, 1);
  assert.equal(q.scoped[0].model, 'Fable');
  assert.equal(q.scoped[0].used, 18, 'trong limits[] trường tên là `percent`, không phải `utilization`');
  assert.equal(q.scoped[0].resetsAt, Date.parse(WEEK_RESET));
});

test('thiếu trường cấp cao nhất thì lùi về limits[] — cùng số, không mất cửa sổ nào', () => {
  const q = parseApiQuota(body({ five_hour: null, seven_day: undefined }), API_NOW, API_NOW);
  assert.equal(q.ok, true);
  assert.equal(q.fiveHour.used, 3, 'lấy từ kind=session');
  assert.equal(q.sevenDay.used, 28, 'lấy từ kind=weekly_all');
});

test('phản hồi không có cửa sổ nào → "đang chờ", không phải "hỏng"', () => {
  const q = parseApiQuota({ five_hour: null, seven_day: null, limits: [] }, API_NOW, API_NOW);
  assert.equal(q.ok, false);
  assert.equal(q.reason, 'empty');
});

test('phản hồi rác trả broken chứ không ném — endpoint không có tài liệu, hình dạng đổi lúc nào không biết', () => {
  assert.equal(parseApiQuota(null, API_NOW, API_NOW).reason, 'broken');
  assert.equal(parseApiQuota('<html>502</html>', API_NOW, API_NOW).reason, 'broken');
  assert.equal(parseApiQuota({ limits: 'không phải mảng' }, API_NOW, API_NOW).reason, 'empty');
});

test('ảnh chụp endpoint cũng cũ đi được, và cũng sai về phía an toàn', () => {
  const q = parseApiQuota(body(), API_NOW - 40 * 60_000, API_NOW);
  assert.equal(q.stale, true);
  assert.equal(q.conservative, true);
  assert.equal(q.ageMs, 40 * 60_000);
});

/**
 * `Retry-After` là thứ đứng giữa "bị 429 một lát" và "bị phạt nặng hơn vì cứ đâm vào".
 * Endpoint này từng trả 1602 giây, gấp năm lần backoff cứng của ta.
 */

const headers = (v) => ({ headers: { get: (k) => (k === 'retry-after' && v != null ? v : null) } });

test('Retry-After dạng số giây được đổi sang mili-giây', () => {
  assert.equal(retryAfterMs(headers('1602'), API_NOW), 1_602_000);
  assert.equal(retryAfterMs(headers('0'), API_NOW), 0);
});

test('Retry-After dạng HTTP-date được quy về khoảng chờ còn lại', () => {
  const at = new Date(API_NOW + 90_000).toUTCString(); // toUTCString cắt phần mili-giây
  assert.equal(retryAfterMs(headers(at), API_NOW), Date.parse(at) - API_NOW);
});

test('Retry-After đã qua thì chờ 0, không ra số âm — số âm làm backoff hết tác dụng', () => {
  assert.equal(retryAfterMs(headers(new Date(API_NOW - 60_000).toUTCString()), API_NOW), 0);
  assert.equal(retryAfterMs(headers('-30'), API_NOW), 0);
});

test('không có header hoặc header rác thì trả null để backoff mặc định lo', () => {
  assert.equal(retryAfterMs(headers(null), API_NOW), null);
  assert.equal(retryAfterMs(headers('lúc nào đó'), API_NOW), null);
});

test('mốc thời gian dạng số vẫn đúng dù là giây hay mili-giây', () => {
  const sec = parseApiQuota(body({ five_hour: { utilization: 5, resets_at: API_NOW / 1000 + 600 } }), API_NOW, API_NOW);
  const ms = parseApiQuota(body({ five_hour: { utilization: 5, resets_at: API_NOW + 600_000 } }), API_NOW, API_NOW);
  assert.equal(sec.fiveHour.resetsInMs, 600_000);
  assert.equal(ms.fiveHour.resetsInMs, 600_000, 'ngưỡng 1e11 tách được hai đơn vị, không cần đoán');
});

/**
 * Mục Keychain. Ca thật ngày 8/11/2026: refresh token chết, Claude Code xoá rỗng token
 * nhưng giữ mục, và board báo nhầm là macOS từ chối quyền suốt hai ngày.
 */
const keychain = (oauth) => JSON.stringify({ mcpOAuth: { srv: { accessToken: 'mcp-secret' } }, claudeAiOauth: oauth });

test('mục còn token: lấy đúng token và hạn, không mang theo gì khác', () => {
  const cred = credOf(keychain({ accessToken: 'tok', refreshToken: 'ref', expiresAt: API_NOW }));
  assert.deepEqual(cred, { token: 'tok', expiresAt: API_NOW });
});

test('mục còn nhưng token bị xoá rỗng: là đăng xuất, không phải "không đọc được"', () => {
  const cred = credOf(keychain({ accessToken: '', refreshToken: '', expiresAt: 0 }));
  assert.deepEqual(cred, { loggedOut: true });
});

test('không có claudeAiOauth hoặc JSON hỏng: không có token', () => {
  assert.equal(credOf(JSON.stringify({ mcpOAuth: {} })), null);
  assert.equal(credOf('không phải json'), null);
});

/**
 * Dự báo tuyến tính.
 *
 * Cả khối này chỉ để bảo vệ một điều: dashboard **không được đoán khi chưa có gì để
 * chia**. Ngoại suy từ một mẫu dài 1% cửa sổ là cách sinh ra báo động giả nhanh nhất,
 * mà báo động giả về hạn mức thì đắt — nó khiến người dùng đổi model hoặc dừng việc.
 */

const H = 3600_000;
const D = 86400_000;

/** Một cửa sổ 5 giờ đã trôi qua `elapsedH` giờ, đã tiêu `used`%. */
const five = (used, elapsedH) =>
  parseApiQuota(
    body({ five_hour: { utilization: used, resets_at: API_NOW + (5 - elapsedH) * H } }),
    API_NOW,
    API_NOW,
  ).fiveHour;

test('nhịp đều thì % dự kiến lúc reset là phép chia thẳng — ai cũng kiểm lại được bằng đầu', () => {
  // 20% trong 1 giờ đầu của khung 5 giờ → giữ nhịp là 100% đúng lúc reset.
  const w = five(20, 1);
  assert.equal(w.forecast.known, true);
  assert.equal(Math.round(w.forecast.projected), 100);
  assert.equal(Math.round(w.forecast.perHour), 20);
  assert.equal(w.forecast.willExhaust, false, 'chạm đúng 100 lúc reset thì chưa phải là cạn TRƯỚC reset');
});

test('nhịp vượt trần → willExhaust kèm mốc cạn nằm TRƯỚC reset', () => {
  const w = five(50, 1); // 50%/giờ, còn 4 giờ → 250% lúc reset
  assert.equal(w.forecast.willExhaust, true);
  assert.equal(Math.round(w.forecast.projected), 250);
  assert.equal(w.forecast.exhaustInMs, H, 'còn 50% ở nhịp 50%/giờ = đúng 1 giờ nữa');
  assert.equal(w.forecast.exhaustAt, API_NOW + H);
});

test('nhịp thong thả thì không có mốc cạn, dù ngoại suy vẫn ra số', () => {
  const w = five(10, 2.5); // 4%/giờ, còn 2,5 giờ → 20% lúc reset
  assert.equal(w.forecast.willExhaust, false);
  assert.equal(w.forecast.exhaustInMs, null, 'cạn sau khi cửa sổ đã lăn thì không phải là cạn');
  assert.equal(Math.round(w.forecast.projected), 20);
});

test('cửa sổ vừa mở thì KHÔNG đoán — chia cho mẫu quá ngắn là bịa ra hoảng loạn', () => {
  const w = five(1, 0.1); // mới 2% cửa sổ, ngoại suy thô sẽ ra 50%
  assert.equal(w.forecast.known, false);
  assert.equal(w.forecast.reason, 'early');
});

test('cửa sổ đã lăn thì không đoán — số hiện tại thuộc chu kỳ cũ', () => {
  const w = five(80, 5.5);
  assert.equal(w.expired, true);
  assert.equal(w.forecast.known, false);
  assert.equal(w.forecast.reason, 'rolled');
});

test('thiếu mốc reset thì không suy ra được đã trôi bao lâu, và nói thẳng là không biết', () => {
  const w = parseQuota({ at: NOW, five_hour: { used_percentage: 40 } }, NOW).fiveHour;
  assert.equal(w.forecast.known, false);
  assert.equal(w.forecast.reason, 'unknown');
});

test('đã kịch trần thì cạn NGAY, không phải "sẽ cạn sau …"', () => {
  const w = five(100, 2);
  assert.equal(w.forecast.exhaustInMs, 0);
  assert.equal(w.forecast.willExhaust, true);
});

test('chưa tiêu gì thì dự báo là 0, không phải chia cho 0', () => {
  const w = five(0, 2);
  assert.equal(w.forecast.known, true);
  assert.equal(w.forecast.projected, 0);
  assert.equal(w.forecast.exhaustInMs, null);
  assert.equal(w.forecast.willExhaust, false);
});

test('khung 7 ngày dùng đúng độ dài 7 ngày — lấy nhầm 5 giờ là nhịp sai 33 lần', () => {
  const w = parseApiQuota(
    body({ seven_day: { utilization: 28, resets_at: API_NOW + 5 * D } }),
    API_NOW,
    API_NOW,
  ).sevenDay;
  assert.equal(w.windowMs, 7 * D);
  assert.equal(Math.round(w.forecast.perHour * 24 * 100) / 100, 14, '28% trong 2 ngày = 14%/ngày');
  assert.equal(Math.round(w.forecast.projected), 98);
});

test('hạn mức tuần theo model cũng có dự báo — nó mới là thứ chặn trước, không phải khung chung', () => {
  const w = parseApiQuota(body(), API_NOW, API_NOW).scoped[0];
  assert.equal(w.windowMs, 7 * D);
  assert.equal(w.forecast.known, true);
});

test('phần cửa sổ đã trôi qua là con số RIÊNG, có cả khi chưa đoán nổi nhịp', () => {
  // Vạch "tiêu đều" trên thanh vẽ từ đây. Nó phải sống sót qua đúng cái lúc dự báo
  // chịu thua (cửa sổ vừa mở) — đó là lúc người xem cần một chỗ bấu víu nhất.
  const w = five(1, 0.1);
  assert.equal(w.forecast.known, false, 'chưa đoán được nhịp');
  assert.equal(Math.round(w.elapsedFrac * 1000) / 1000, 0.02, 'nhưng vẫn biết đã trôi 2% cửa sổ');
});

test('phần đã trôi bị kẹp trong 0–1 — vạch không được rơi ra ngoài thanh', () => {
  assert.equal(five(50, 5.5).elapsedFrac, 1, 'cửa sổ đã lăn');
  assert.equal(five(10, -1).elapsedFrac, 0, 'mốc reset xa hơn cả độ dài cửa sổ');
  assert.equal(parseQuota({ at: NOW, five_hour: { used_percentage: 4 } }, NOW).fiveHour.elapsedFrac, null);
});

/* ── Dự phóng theo nhịp: max(24h, 48h, tốc độ cũ) ───────────────────────────── */

/**
 * `forecastWith` chỉ khác `forecastOf` ở MỘT chỗ: vận tốc được phép lấy từ 24/48 giờ gần
 * nhất khi chúng NHANH hơn trung bình từ đầu cửa sổ. Mọi ca không đo được — thiếu vệt, vệt
 * chưa phủ, cửa sổ ngắn hơn quãng nhìn lại, nhịp gần chậm hơn — đều phải rơi về ĐÚNG kết
 * quả cũ, không xấp xỉ: khác đường cũ mà không có phép đo nào đứng sau là bịa.
 */

const WK = 7 * D;

/** Cửa sổ tuần đã trôi 5 ngày, còn 2 ngày — ca "nghỉ đầu tuần rồi cắm mặt cuối tuần". */
const wkNow = NOW;
const wkReset = wkNow + 2 * D;

test('nghỉ 5 ngày rồi bùng 24 giờ: nhịp 24h thắng, dự phóng đi theo nó', () => {
  const trail = [
    { at: wkNow - 5 * D, used: 0 },
    { at: wkNow - 2 * D, used: 2 },
    { at: wkNow - 1 * D, used: 2 },
    { at: wkNow - 12 * H, used: 6 },
  ];
  const f = forecastWith(10, wkReset, WK, wkNow, trail);
  // tốc độ cũ 10%/5 ngày = 2%/ngày · nhịp 24h = (10−2)/1 ngày = 8%/ngày → thắng
  assert.equal(f.known, true);
  assert.equal(f.paceMs, 24 * H, 'quãng thắng phải được khai ra');
  assert.ok(Math.abs(f.perHour - 8 / 24) < 1e-9);
  assert.ok(Math.abs(f.projected - 26) < 1e-9, `10 + 8%/ngày × 2 ngày = 26, nhận ${f.projected}`);
  assert.equal(f.willExhaust, false);
});

test('24 giờ im ắng nhưng 48 giờ có việc: nhịp 48h thắng', () => {
  const trail = [
    { at: wkNow - 5 * D, used: 0 },
    { at: wkNow - 2 * D, used: 4 },
    { at: wkNow - 1 * D, used: 20 },
  ];
  const f = forecastWith(20, wkReset, WK, wkNow, trail);
  // 24h: (20−20)/1d = 0 · 48h: (20−4)/2d = 8%/ngày · cũ: 4%/ngày → 48h thắng
  assert.equal(f.paceMs, 48 * H);
  assert.ok(Math.abs(f.projected - (20 + (16 / (2 * D)) * 2 * D)) < 1e-9);
});

test('nhịp gần CHẬM hơn trung bình thì giữ nguyên đường cũ — max không có chiều xuống', () => {
  // Cắm mặt đầu tuần rồi nghỉ: 50% trong 3 ngày đầu, hai ngày nay đứng im.
  const trail = [
    { at: wkNow - 5 * D, used: 0 },
    { at: wkNow - 2 * D, used: 49 },
    { at: wkNow - 1 * D, used: 50 },
  ];
  const f = forecastWith(50, wkReset, WK, wkNow, trail);
  assert.deepEqual(f, forecastOf(50, wkReset, WK, wkNow), 'phải là CHÍNH kết quả cũ, không xấp xỉ');
});

test('không có vệt, hoặc vệt chưa phủ tới 24 giờ, đều rơi về đúng đường cũ', () => {
  const base = forecastOf(30, wkReset, WK, wkNow);
  assert.deepEqual(forecastWith(30, wkReset, WK, wkNow, null), base);
  assert.deepEqual(forecastWith(30, wkReset, WK, wkNow, []), base);
  // Vệt mới mở 1 tiếng — chưa với tới mốc 24h nào. Một tiếng chứ không dài hơn: mẫu nằm
  // trước 7 giờ sáng thì nấc "từ 7 giờ sáng" đo được, mà nấc ấy chỉ mở từ 9 giờ, nên một
  // mẫu cách 1 tiếng không bao giờ nằm trước 7 giờ, ở bất kỳ múi giờ nào CI chạy.
  assert.deepEqual(forecastWith(30, wkReset, WK, wkNow, [{ at: wkNow - 1 * H, used: 28 }]), base);
});

test('khung 5 giờ tự rút về đường cũ — cả hai quãng nhìn lại đều dài hơn cửa sổ', () => {
  const reset5 = wkNow + 2 * H; // đã trôi 3 giờ
  const trail = [
    { at: wkNow - 3 * H, used: 0 },
    { at: wkNow - 1 * H, used: 40 },
  ];
  assert.deepEqual(forecastWith(50, reset5, 5 * H, wkNow, trail), forecastOf(50, reset5, 5 * H, wkNow));
});

test('lượt đọc lẻ trả số thấp hơn mốc so: vận tốc kẹp 0, không thành dự phóng âm', () => {
  const trail = [
    { at: wkNow - 5 * D, used: 0 },
    { at: wkNow - 1 * D, used: 15 },
  ];
  assert.deepEqual(forecastWith(10, wkReset, WK, wkNow, trail), forecastOf(10, wkReset, WK, wkNow));
});

test('nhịp 24h đâm trần: willExhaust bật và mốc cạn tính theo nhịp MỚI', () => {
  const trail = [
    { at: wkNow - 5 * D, used: 0 },
    { at: wkNow - 1 * D, used: 20 },
  ];
  const f = forecastWith(60, wkReset, WK, wkNow, trail);
  // nhịp 24h = 40%/ngày → cạn 40% còn lại sau đúng 1 ngày, trước mốc reset 2 ngày
  assert.equal(f.willExhaust, true);
  assert.ok(Math.abs(f.exhaustInMs - D) < 1e-6);
  assert.equal(f.exhaustAt, wkNow + f.exhaustInMs);
});

test('forecast chưa đoán được (early/rolled/unknown) thì vệt không cứu — giữ nguyên known:false', () => {
  const trail = [{ at: wkNow - 1 * D, used: 5 }];
  // Cửa sổ lăn kiểu AG: mốc reset luôn cách đủ một cửa sổ → phần đã trôi ≈ 0.
  const f = forecastWith(38, wkNow + WK, WK, wkNow, trail);
  assert.equal(f.known, false);
});

/* ── Nấc "từ 7 giờ sáng cùng ngày" ──────────────────────────────────────────────
   Mọi mốc ở đây dựng bằng `new Date(năm, tháng, ngày, giờ)`, tức giờ ĐỊA PHƯƠNG của máy chạy
   test, vì nấc này đo theo đồng hồ treo tường. Viết bằng một chuỗi có múi giờ cố định thì CI
   chạy ở Los Angeles, Kiritimati và Chatham sẽ thấy 7 giờ sáng rơi vào ba chỗ khác nhau. */

const local = (d, h, m = 0) => new Date(2026, 9, d, h, m).getTime();

test('nấc 7 giờ chỉ mở từ 9 giờ sáng, và dài đúng bằng quãng từ 7 giờ tới giờ', () => {
  assert.equal(morningLookbackMs(local(22, 6, 30)), null, 'trước 7 giờ thì chưa có sáng nay');
  assert.equal(morningLookbackMs(local(22, 8, 59)), null, 'chưa đủ 2 giờ để chia');
  assert.equal(morningLookbackMs(local(22, 9)), local(22, 9) - local(22, 7));
  assert.equal(morningLookbackMs(local(22, 18, 50)), local(22, 18, 50) - local(22, 7));
});

test('ca 22/10: làm từ 9 giờ tới 18:50, nấc 7 giờ thắng nấc 24 giờ vì cắt bỏ phần đêm', () => {
  const now = local(22, 18, 50);
  const reset = local(23, 1);
  const trail = [
    { at: local(20, 18), used: 36 },
    { at: local(21, 18, 50), used: 38 },
    { at: local(22, 7), used: 38 },
    { at: local(22, 9), used: 38 },
  ];
  const f = forecastWith(81, reset, WK, now, trail);
  const look = now - local(22, 7);
  assert.equal(f.paceMs, look, 'quãng thắng phải là nấc 7 giờ');
  assert.ok(Math.abs(f.perHour - (43 / look) * H) < 1e-9, `43% chia cho quãng từ 7 giờ, nhận ${f.perHour}`);
  // Nấc 24 giờ một mình chỉ ra 1,79%/giờ và 92%: đúng con số người dùng thấy là vô lý.
  assert.equal(f.willExhaust, true);
  assert.ok(f.exhaustAt < reset, 'giữ nhịp từ sáng thì cạn trước mốc reset 01:00');
});

test('trước 9 giờ sáng thì nấc 7 giờ đứng ngoài, dự phóng là đúng kết quả của ba nấc cũ', () => {
  const now = local(22, 8, 30);
  const reset = local(23, 1);
  // 24h: 10% / 24 giờ thắng đường từ đầu cửa sổ (40% / 151,5 giờ). Mẫu 06:59 mà lọt vào thì
  // nấc 7 giờ ra 10% / 1,5 giờ và thắng hết, nên `paceMs` nói được nấc ấy có đứng ngoài không.
  const trail = [
    { at: local(21, 8, 30), used: 30 },
    { at: local(22, 6, 59), used: 30 },
  ];
  const f = forecastWith(40, reset, WK, now, trail);
  assert.equal(f.paceMs, 24 * H);
});

test('khung 5 giờ không nhận nấc 7 giờ, kể cả khi nấc ấy ngắn hơn phần cửa sổ đã trôi', () => {
  const now = local(22, 10);
  const reset = local(22, 10, 30); // mở lúc 05:30, đã trôi 4,5 giờ, nấc 7 giờ dài 3 giờ
  const trail = [
    { at: local(22, 5, 30), used: 0 },
    { at: local(22, 6, 59), used: 0 },
  ];
  assert.deepEqual(forecastWith(30, reset, 5 * H, now, trail), forecastOf(30, reset, 5 * H, now));
});

/* ── Sổ chủ sở hữu DATA_DIR ──────────────────────────────────────────────────── */

/**
 * Hai tiến trình dashboard cùng một `DATA_DIR` không trộn dữ liệu mà đè lên nhau, vì
 * mỗi tracker giữ memo riêng trong bộ nhớ rồi ghi trọn file. Chu kỳ hạn mức do bản kia
 * thêm mất vĩnh viễn, nên `config.js` nhận diện ca ấy lúc khởi động và cảnh báo.
 *
 * Các ca chạy trong tiến trình này đều truyền `dir` và `pid` tường minh, còn các ca sinh
 * tiến trình con thì đặt `NOW_DATA_DIR` sang thư mục tạm. Không ca nào chạm `DATA_DIR`
 * thật, và đó là lý do khối này ở chung được với các ca hạn mức mà không cần `import`
 * động như `hosts.test.js`.
 */

/**
 * Thư mục tạm được ghi sổ lại để `after` dọn. Đo hôm nay bằng cách gỡ đúng dòng `after`
 * ở dưới: một lượt chạy file này bỏ lại 15 thư mục trong `$TMPDIR`, và chúng tích luỹ
 * mãi vì không ai xoá `$TMPDIR` hộ.
 */
const madeDirs = [];
const ownerDir = () => {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 'now-owner-'));
  madeDirs.push(d);
  return d;
};
after(() => madeDirs.forEach((d) => fs.rmSync(d, { recursive: true, force: true })));

/** Một pid chắc chắn đã chết: sinh tiến trình con, chờ nó thoát hẳn rồi lấy pid. */
function deadPid() {
  const r = spawnSync(process.execPath, ['-e', '0']);
  assert.equal(r.status, 0, 'không sinh nổi tiến trình con thì ca này vô nghĩa');
  return r.pid;
}

test('thư mục còn trống thì không có chủ cũ, nhưng sổ được ghi ngay lượt đầu', () => {
  const dir = ownerDir();
  assert.equal(claimDataDir({ dir, pid: 4242, now: 111 }), null);
  assert.deepEqual(readOwner(dir), { pid: 4242, startedAt: 111 });
});

test('chủ cũ CÒN SỐNG và khác pid → trả về chủ cũ, và sổ sang tên cho người mới', () => {
  const dir = ownerDir();
  // pid của chính bộ test là pid sống chắc chắn nhất có thể mượn.
  claimDataDir({ dir, pid: process.pid, now: 100 });
  const prev = claimDataDir({ dir, pid: process.pid + 1, now: 200 });
  assert.equal(prev?.pid, process.pid);
  assert.equal(readOwner(dir).pid, process.pid + 1, 'ghi đè chứ không nhường: bản mới vẫn được chạy');
});

test('chủ cũ đã chết thì im lặng — sổ mồ côi sau một lần tắt máy là chuyện thường ngày', () => {
  const dir = ownerDir();
  claimDataDir({ dir, pid: deadPid(), now: 100 });
  assert.equal(claimDataDir({ dir, pid: process.pid, now: 200 }), null);
});

test('cùng một pid nhận lại thư mục của chính nó thì không phải là đụng độ', () => {
  const dir = ownerDir();
  claimDataDir({ dir, pid: process.pid, now: 100 });
  assert.equal(claimDataDir({ dir, pid: process.pid, now: 200 }), null);
});

test('sổ rác hay pid rác đều trả null chứ không ném — hỏng sổ không được chặn khởi động', () => {
  const dir = ownerDir();
  fs.writeFileSync(ownerFile(dir), '{ cụt');
  assert.equal(readOwner(dir), null);
  assert.equal(claimDataDir({ dir, pid: process.pid }), null);

  fs.writeFileSync(ownerFile(dir), JSON.stringify({ pid: 'không phải số' }));
  assert.equal(readOwner(dir), null);

  fs.writeFileSync(ownerFile(dir), JSON.stringify({ pid: 0 }));
  assert.equal(readOwner(dir), null, 'pid 0 nghĩa là cả nhóm tiến trình, không bao giờ là chủ hợp lệ');
});

test('thư mục chưa tồn tại thì tự tạo, không ném ENOENT', () => {
  const dir = path.join(ownerDir(), 'chưa', 'có');
  assert.equal(claimDataDir({ dir, pid: 7, now: 1 }), null);
  assert.equal(readOwner(dir).pid, 7);
});

test('isPidAlive: EPERM vẫn là còn sống, chỉ ESRCH mới là đã chết', () => {
  assert.equal(isPidAlive(process.pid), true);
  assert.equal(isPidAlive(deadPid()), false);
  // pid 1 (launchd/init) luôn sống và thuộc root, nên đây là ca EPERM khi test chạy
  // dưới tài khoản thường; chạy dưới root thì nó thành ca thường. Cả hai đều phải true.
  assert.equal(isPidAlive(1), true);
  assert.equal(isPidAlive(0), false);
  assert.equal(isPidAlive(-5), false);
  assert.equal(isPidAlive(1.5), false);
  assert.equal(isPidAlive(undefined), false);
});

test('cảnh báo in đúng MỘT dòng, có pid kia và có đường thoát', () => {
  const dir = ownerDir();
  const lines = [];
  claimDataDir({ dir, pid: process.pid, now: 100 });
  const prev = warnSharedDataDir({ dir, pid: process.pid + 1, log: (m) => lines.push(m) });
  assert.equal(prev?.pid, process.pid);
  assert.equal(lines.length, 1);
  assert.match(lines[0], new RegExp(String(process.pid)));
  assert.match(lines[0], /NOW_DATA_DIR/, 'cảnh báo phải nói được cách sửa, không chỉ nói là hỏng');
});

test('không đụng độ thì không in gì cả — cảnh báo thừa dạy người ta bỏ qua log', () => {
  const dir = ownerDir();
  const lines = [];
  assert.equal(warnSharedDataDir({ dir, pid: process.pid, log: (m) => lines.push(m) }), null);
  assert.deepEqual(lines, []);
});

/* ── Ai được nhận thư mục: phép canh điểm vào ────────────────────────────────── */

/**
 * Phần giòn nhất của lưới đỡ là câu hỏi "tiến trình này có phải server không", vì nó
 * hỏng theo kiểu im lặng: canh sai thì cảnh báo tắt hẳn mà không ca nào đỏ, còn canh
 * rộng quá thì chính bộ test ghi sổ vào `~/.now-dashboard` thật rồi cướp thư mục của
 * service đang chạy. Đó là tai nạn `session-hosts.json` mà `test/hosts.test.js` kể lại.
 * Vì vậy khối này khoá CẢ HAI chiều hỏng.
 */

const REPO = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const SERVER_JS = path.join(REPO, 'server.js');
const CONFIG_URL = new URL('../src/config.js', import.meta.url).href;

/**
 * Chạy `src/config.js` trong một tiến trình con giả làm điểm vào `entry`, rồi hỏi lại
 * xem sổ có được ghi không.
 *
 * Ghi đè `process.argv[1]` TRƯỚC `import()` động là cách dựng lại đúng ca thật mà không
 * phải bật server HTTP lên: `config.js` đọc `argv[1]` đúng một lần, lúc module được
 * nạp. `NOW_DATA_DIR` luôn trỏ thư mục tạm, nên phép canh có hỏng thì sổ rác cũng rơi
 * vào đó chứ không rơi vào sổ thật của người dùng.
 */
function claimsWhenEntryIs(entry) {
  const dir = ownerDir();
  const child = `
    import fs from 'node:fs';
    process.argv[1] = process.env.T_ENTRY;
    await import(process.env.T_CONFIG);
    process.stdout.write(fs.existsSync(process.env.T_OWNER) ? 'CLAIMED' : 'CLEAN');
  `;
  const r = spawnSync(process.execPath, ['--input-type=module', '-e', child], {
    encoding: 'utf8',
    env: {
      ...process.env,
      NOW_DATA_DIR: dir,
      T_ENTRY: entry,
      T_CONFIG: CONFIG_URL,
      T_OWNER: ownerFile(dir),
    },
  });
  assert.equal(r.status, 0, `tiến trình con chết: ${r.stderr}`);
  return r.stdout;
}

test('chạy thẳng server.js thì tiến trình nhận thư mục — không có dòng này thì cả lưới đỡ vô dụng', () => {
  assert.equal(claimsWhenEntryIs(SERVER_JS), 'CLAIMED');
});

test('vào qua bin `now-dash` (symlink, tên khác) vẫn nhận thư mục', () => {
  // Dựng lại đúng thứ npm tạo cho `bin: { "now-dash": "./server.js" }`: một symlink tên
  // khác trỏ về server.js, và Node giữ nguyên đường ấy trong argv[1] chứ không giải nó.
  const link = path.join(ownerDir(), 'now-dash');
  fs.symlinkSync(SERVER_JS, link);
  assert.equal(claimsWhenEntryIs(link), 'CLAIMED');
});

test('một file LẠ tên đúng server.js thì KHÔNG được nhận thư mục', () => {
  // Chiều hỏng thứ hai: canh theo tên file thì bất kỳ script nào tên server.js cũng cướp
  // được sổ, kể cả script của người khác đang nạp module này để đọc hằng số.
  const impostor = path.join(ownerDir(), 'server.js');
  fs.writeFileSync(impostor, '');
  assert.equal(claimsWhenEntryIs(impostor), 'CLEAN');
});

test('bộ test và `npm run state` nạp config.js nhưng không được nhận thư mục', () => {
  // `import.meta.url` của chính file test này đóng vai điểm vào kiểu "module bị nạp".
  assert.equal(claimsWhenEntryIs(fileURLToPath(import.meta.url)), 'CLEAN');
  assert.equal(isServerProcess(fileURLToPath(import.meta.url)), false);
});

test('isServerProcess so bằng realpath, không bằng tên file', () => {
  assert.equal(isServerProcess(SERVER_JS), true);
  // `/tmp` là symlink của `/private/tmp` trên macOS: hai chuỗi khác nhau, một file.
  const link = path.join(ownerDir(), 'now-dash');
  fs.symlinkSync(SERVER_JS, link);
  assert.equal(isServerProcess(link), true);

  assert.equal(isServerProcess(undefined), false, 'node -e và REPL không có argv[1]');
  assert.equal(isServerProcess(''), false);
  assert.equal(isServerProcess(path.join(REPO, 'không-có-file-này.js')), false, 'realpath ném thì trả false');
});
