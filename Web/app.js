'use strict';

const $ = selector => document.querySelector(selector);
const $$ = selector => document.querySelectorAll(selector);
const paths = {
  panel:'M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM9 4v16',
  chart:'M3 3v16q0 2 2 2h16M8 15V9m5 6V4m5 11v-4',
  expand:'M4 9V4h5m6 0h5v5m0 6v5h-5M9 20H4v-5',
  collapse:'M9 4v5H4m11-5v5h5M4 15h5v5m11-5h-5v5',
  archive:'M3 4h18v5H3zM5 9v11h14V9m-9 4h4',
  check:'m4 12 5 5 11-11',
  event:'M12 3l9 9-9 9-9-9z',
  left:'m15 6-6 6 6 6', right:'m9 6 6 6-6 6',
  branch:'M5 3v12a2 2 0 0 0 2 2h7M5 7h11m2 6v8m-4-4h8',
  move:'M3 7h12m-4-4 4 4-4 4M21 17H9m4-4-4 4 4 4',
  volume:'M11 4 5.5 9H2v6h3.5l5.5 5z M15 8a6 6 0 0 1 0 8m3-11a10 10 0 0 1 0 14',
  mute:'M11 4 5.5 9H2v6h3.5l5.5 5z M16 9l6 6m0-6-6 6',
  moon:'M20.7 14A9 9 0 0 1 10 3.3 9 9 0 1 0 20.7 14Z',
  sun:'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.4 1.4M19 5l-1.4 1.4M5 19l1.4-1.4M19 19l-1.4-1.4',
  gear:'M9.5 4.5 10.3 2h3.4l.8 2.5 2.1 1.2 2.6-.5 1.7 3-1.8 2v3.5l1.8 2.1-1.7 3-2.6-.5-2.1 1.2-.8 2.5h-3.4l-.8-2.5-2.1-1.2-2.6.5-1.7-3 1.8-2.1v-3.5l-1.8-2 1.7-3 2.6.5Z M15.4 12a3.4 3.4 0 1 1-6.8 0 3.4 3.4 0 1 1 6.8 0',
  watch:'M20 14a8 8 0 1 1-16 0 8 8 0 0 1 16 0M9 2h6m-3 0v4m0 8 3-4m3-2 2-2',
  cup:'M3 9h14v5c0 3-2 5-5 5H8c-3 0-5-2-5-5zM17 10h2a2.7 2.7 0 0 1 0 5.4h-2M6 3v2.5M10 2v3.5M14 3v2.5M2 22h17',
  chair:'M5 10V7a3 3 0 0 1 3-3h8a3 3 0 0 1 3 3v3M7 14H17v-1.5a2.5 2.5 0 0 1 5 0V17a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-4.5a2.5 2.5 0 0 1 5 0zM5 19v2m14-2v2',
  clock:'M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0M12 6.4v6l3.5 2',
  calendar:'M3 7a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM3 10h18M8 3v4m8-4v4',
  play:'M6 4.9q0-2.4 2.1-1.1l12 7.1q1.8 1.1 0 2.2l-12 7.1Q6 21.5 6 19.1Z',
  pause:'M6 4h3v16H6zM15 4h3v16h-3z',
  reset:'M3.5 4v6H9 M3.5 10a8.6 8.6 0 1 1 1.3 7.1',
  skip:'M5 5.6q0-1.5 1.4-.6l9.6 6.2q1.3.8 0 1.6L6.4 19q-1.4.9-1.4-.6z M19.5 5v14',
  repeat:'M3 11V9a4 4 0 0 1 4-4h13m-3-3 3 3-3 3M21 13v2a4 4 0 0 1-4 4H4m3 3-3-3 3-3',
  down:'m6 9 6 6 6-6', up:'m6 15 6-6 6 6',
  more:'M4 12h.01M12 12h.01M20 12h.01',
  plus:'M4 12h16M12 4v16', close:'M6 6l12 12M6 18 18 6',
  edit:'m4 15 12-12q1-1 2 0l3 3q1 1 0 2L9 20l-6 1zM14 5l5 5',
  batch:'M3 5h2m4 0h12M3 12h2m4 0h12M3 19h2m4 0h7',
  trash:'M3 6h18M9 6V3h6v3m-10 0 1 14q0 1 1 1h10q1 0 1-1l1-14M10 10v7m4-7v7',
  power:'M12 2v10M6 5a9 9 0 1 0 12 0',
  clear:'M3 7h10m-10 5h7m-7 5h5m4-2 3 3 6-7'
};

function icon(name) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  const path = document.createElementNS(svg.namespaceURI, 'path');
  svg.setAttribute('class', 'icon');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('stroke', 'currentColor');
  svg.setAttribute('stroke-width', name === 'more' ? 3.5 : 1.8);
  svg.setAttribute('stroke-linecap', 'round');
  svg.setAttribute('stroke-linejoin', 'round');
  svg.setAttribute('fill', ['play', 'pause'].includes(name) ? 'currentColor' : 'none');
  svg.setAttribute('aria-hidden', 'true');
  path.setAttribute('d', paths[name]);
  svg.append(path);
  return svg;
}

function label(el, value) {
  el.title = value;
  el.setAttribute('aria-label', value);
}

$$('[data-icon]').forEach(el => el.prepend(icon(el.dataset.icon)));
for (let i = 0; i < 60; i++) {
  const tick = document.createElementNS('http://www.w3.org/2000/svg', 'line');
  tick.setAttribute('x1', 180);
  tick.setAttribute('x2', 180);
  tick.setAttribute('y1', 27);
  tick.setAttribute('y2', i % 5 ? 32 : 38);
  if (i % 5 === 0) tick.setAttribute('class', 'major');
  tick.setAttribute('transform', 'rotate(' + (i * 6) + ' 180 180)');
  $('#ticks').append(tick);
}

let state, offset = 0, lastDay, previousTasks, online = false, stopped = false;
let toastTimer, lastAlert = -1, lastSync = 0;
const names = { focus:'专注', short:'短休', long:'长休' };
const descriptions = {
  manual:'每次到点提醒，点击开始后进入下一段。',
  semi:'专注结束自动休息，休息结束等你开始专注。',
  auto:'专注和休息自动交替，直到暂停或重置。'
};

function toast(text, undo = false) {
  clearTimeout(toastTimer);
  const bar = $('#toast');
  (Array.from($$('dialog[open]')).at(-1) || document.body).append(bar);
  $('#toast span').textContent = text;
  $('#undo').hidden = !undo;
  bar.hidden = false;
  toastTimer = setTimeout(() => { bar.hidden = true; }, undo ? 7000 : 3600);
}
for (const dialog of $$('dialog')) dialog.addEventListener('close', () => {
  if (dialog.contains($('#toast'))) document.body.append($('#toast'));
});

let audio;
function unlockAudio() {
  try {
    audio ??= new AudioContext();
    if (audio.state === 'suspended') audio.resume().catch(() => {});
  } catch {}
}
document.addEventListener('pointerdown', unlockAudio);
document.addEventListener('keydown', unlockAudio);
function chime() {
  if (!audio || audio.state !== 'running') return;
  [659, 880, 988].forEach((frequency, i) => {
    const osc = audio.createOscillator();
    const gain = audio.createGain();
    const t = audio.currentTime + i * .19;
    osc.frequency.value = frequency;
    gain.gain.setValueAtTime(.0001, t);
    gain.gain.exponentialRampToValueAtTime(.14, t + .012);
    gain.gain.exponentialRampToValueAtTime(.0001, t + .9);
    osc.connect(gain).connect(audio.destination);
    osc.start(t);
    osc.stop(t + 1);
  });
}

function stats() {
  const date = new Date(Date.now() + offset);
  const day = [date.getFullYear(), String(date.getMonth()+1).padStart(2,'0'),
    String(date.getDate()).padStart(2,'0')].join('-');
  const record = state.history[day];
  const minutes = minuteLabel(dailyFocus(record,date,state.timer,+date));
  if (day === lastDay && minutes === $('#minutes strong').textContent) return;
  const rollover = lastDay && day !== lastDay;
  lastDay = day;
  if (rollover) renderTasks();
  $('#today').textContent = (date.getMonth()+1) + '月' + date.getDate() + '日  周' + '日一二三四五六'[date.getDay()];
  $('#today').dateTime = day;
  $('#completed-today').textContent = completedTasks(record).length;
  $('#minutes strong').textContent = minutes;
  $('#minutes').classList.toggle('compact', Number(minutes) >= 1000);
  if (rollover || !$('#calendar').hidden) document.dispatchEvent(new Event('pomodoro:time'));
}

function tick() {
  if (!state || stopped) return;
  const t = state.timer;
  const remaining = t.status === 'running' ? Math.max(0, Math.min(t.duration, t.deadline-Date.now()-offset)) : t.remaining;
  const seconds = Math.ceil(remaining / 1000);
  const display = String(Math.floor(seconds / 60)).padStart(2,'0') + ':' + String(seconds % 60).padStart(2,'0');
  if ($('#time').textContent !== display) {
    $('#time').textContent = display;
    $$('.mini-time').forEach(el=>el.textContent=display);
  }
  $('#time').classList.toggle('wide', display.length > 5);
  $('#progress').style.strokeDashoffset = 1000 * (1 - remaining / t.duration);
  const title = (t.status === 'paused' ? '已暂停 ' : '') + display + ' ' + names[t.phase] + ' · 番茄钟';
  if (document.title !== title) document.title = title;
  stats();
  if (!remaining && online && Date.now() - lastSync > 2000) sync();
}

function render() {
  const { settings:s, timer:t, selectedId, tasks } = state;
  const focus = t.phase === 'focus';
  const doc = document.documentElement;
  doc.classList.toggle('dark', s.dark);
  doc.classList.toggle('rest', !focus);
  $('meta[name="theme-color"]').content = s.dark ? '#181a1d' : '#f7f8f7';
  $('#sound').replaceChildren(icon(s.sound ? 'volume' : 'mute'));
  label($('#sound'), s.sound ? '关闭提示音' : '开启提示音');
  $('#theme').replaceChildren(icon(s.dark ? 'sun' : 'moon'));
  label($('#theme'), s.dark ? '切换浅色模式' : '切换深色模式');
  $$('[data-phase]').forEach(b => b.setAttribute('aria-pressed', b.dataset.phase === t.phase));
  $('#mode').value = s.mode;
  $('#mode').title = descriptions[s.mode];
  const running = t.status === 'running';
  const start = t.status === 'paused' ? '继续' : '开始';
  $('#toggle').replaceChildren(icon(running ? 'pause' : 'play'), running ? '暂停' : start + names[t.phase]);
  $('.mini-phase').textContent = names[t.phase] + (t.status === 'paused' ? ' · 暂停' : '');
  $('#mini-toggle').replaceChildren(icon(running ? 'pause' : 'play'));
  label($('#mini-toggle'), (running ? '暂停' : start) + names[t.phase]);
  const selected = tasks.find(item => !item.done && item.id === (t.status === 'idle' ? selectedId : t.owner?.id));
  const onDial = $('#task-on-dial');
  onDial.hidden = !selected || !focus;
  onDial.textContent = onDial.title = selected?.name || '';
  const rounds = state.cycleRounds || s.rounds;
  const current = t.phase === 'long' ? rounds : Math.min(rounds, state.completedInCycle + (focus ? 1 : 0));
  $('#round').textContent = focus ? '第 ' + current + ' / ' + rounds + ' 轮' : names[t.phase] + '时间';
  const dots = $('#dots');
  dots.replaceChildren();
  dots.classList.toggle('dense', rounds > 10);
  for (let i = 0; i < rounds; i++) {
    const dot = document.createElement('i');
    if (focus && current === i+1) dot.className = 'current';
    else if (i < current) dot.className = 'finished';
    dots.append(dot);
  }
  lastDay = null;
  tick();
  const key = JSON.stringify([tasks, selectedId, state.canUndo, state.history[lastDay]?.planned]);
  if (previousTasks !== key) {
    previousTasks = key;
    renderTasks();
  }
}

function receive(data) {
  if (state && data.revision < state.revision) return;
  if (data.ended && lastAlert < data.revision) {
    lastAlert = data.revision;
    if (data.settings.sound && data.playAlert !== false) chime();
    const next = names[data.timer.phase];
    toast(names[data.ended] + '结束，' + (data.timer.status === 'running' ? '已开始' : '准备开始') + next);
  }
  offset = data.now - Date.now();
  if (state && state.revision === data.revision) { state.backupDate = data.backupDate; tick(); return; }
  state = data;
  render();
  document.dispatchEvent(new Event('pomodoro:state'));
  if ($('#preferences').open) describeSettings();
}

const drawerMode = matchMedia('(max-width:940px)');
const compactMode = matchMedia('(max-width:1149px)');
let collapsed = compactMode.matches;
function syncNavigation() {
  const narrow = drawerMode.matches;
  const drawer = narrow && document.body.classList.contains('drawer-open');
  const expanded = narrow ? drawer : !collapsed;
  document.body.classList.toggle('compact', !narrow && collapsed);
  document.body.classList.toggle('drawer-open',drawer);
  $('#drawer-shade').hidden = !drawer;
  $('#sidebar-toggle').setAttribute('aria-expanded',expanded);
  label($('#sidebar-toggle'),expanded ? '收起侧栏' : '展开侧栏');
  $('#sidebar').inert = !online || (narrow && !drawer);
  for (const el of $$('.top,#home,#calendar')) el.inert = !online || drawer;
}
function closeDrawer() {
  if (!document.body.classList.contains('drawer-open')) return;
  document.body.classList.remove('drawer-open');
  syncNavigation();
  $('#sidebar-toggle').focus({preventScroll:true});
}
$('#sidebar-toggle').onclick = () => {
  if (drawerMode.matches) document.body.classList.add('drawer-open');
  else collapsed = !collapsed;
  syncNavigation();
  if (drawerMode.matches) $('.sections [aria-current]').focus();
};
$('#drawer-shade').onclick = $('#drawer-close').onclick = closeDrawer;
drawerMode.addEventListener('change',syncNavigation);
compactMode.addEventListener('change',()=>{
  collapsed = compactMode.matches;
  syncNavigation();
});
syncNavigation();
function connectivity(connected, message) {
  online = connected;
  $('#network').hidden = connected;
  $('#network').textContent = message || '';
  syncNavigation();
}
bridge.subscribe();
function quit(desktop = false) {
  stopped = true;
  bridge.close();
  $$('dialog[open]').forEach(d => d.close());
  closeMenu();
  document.title = '番茄钟已退出';
  connectivity(false, desktop ? '网页已退出，Mac 版仍在运行。可以关闭此标签页。' : 'Mac 版已退出。重新打开应用后，点地球按钮即可继续。');
}

async function sync() {
  lastSync = Date.now();
  if (!online || stopped) return;
  try {
    const res = await bridge.request('/api/state');
    if (res.ok) receive(await res.json());
  } catch { /* The event stream owns the reconnect indicator. */ }
}
document.addEventListener('visibilitychange', () => {
  if (!document.hidden) { tick(); sync(); }
});
setInterval(tick, 250);

async function act(action, revision = state?.revision) {
  if (!online || !state) { toast('请等待本地服务重新连接'); return false; }
  try {
    const res = await bridge.request('/api/action', { method:'POST', headers:{ 'Content-Type':'application/json' },
      body:JSON.stringify({ ...action, revision }) });
    const data = await res.json();
    if (data.state) receive(data.state);
    if (!res.ok) { toast(data.error); return false; }
    receive(data);
    return true;
  } catch {
    toast('暂时无法连接番茄钟，请稍后重试');
    return false;
  }
}

function confirmAction(title, info, button) {
  const d = $('#confirm');
  $('#confirm-title').textContent = title;
  $('#confirm-info').textContent = info;
  $('#confirm-ok').textContent = button;
  d.returnValue = '';
  d.showModal();
  return new Promise(resolve => {
    d.addEventListener('close', () => resolve(d.returnValue === 'ok'), { once:true });
  });
}

$('#toggle').onclick = () => act({ type:state.timer.status === 'running' ? 'pause' : 'start' });
$('#mini-toggle').onclick = () => $('#toggle').click();
async function changePhase(action, verb) {
  const before = state.revision;
  if (state.timer.status !== 'idle' &&
      !await confirmAction(verb + '？', '当前计时进度将清零，已完成的番茄会保留。', verb)) return;
  if (state.revision === before) await act(action);
  else toast('当前状态已更新，请重新选择');
}
$('#reset').onclick = () => changePhase({ type:'reset' }, '重置计时');
$('#skip').onclick = () => changePhase({ type:'skip' }, '跳过当前阶段');
$$('[data-phase]').forEach(b => b.onclick = () => {
  const phase = b.dataset.phase;
  if (phase !== state.timer.phase) changePhase({ type:'phase', phase }, '切换到' + names[phase]);
});
$('#mode').onchange = async e => {
  if (await act({ type:'settings', settings:{ mode:e.target.value } })) toast(descriptions[state.settings.mode]);
  else render();
};
$('#sound').onclick = async () => {
  if (await act({ type:'settings', settings:{ sound:!state.settings.sound } })) {
    if (state.settings.sound) chime();
    toast(state.settings.sound ? '已开启提示音' : '已关闭提示音');
  }
};
$('#theme').onclick = () => act({ type:'settings', settings:{ dark:!state.settings.dark } });
$('#minimal').onclick = () => {
  const minimal = document.body.classList.toggle('minimal');
  const button = $('#minimal');
  button.setAttribute('aria-pressed',minimal);
  label(button,minimal ? '退出专注视图' : '进入专注视图');
  button.replaceChildren(icon(minimal?'collapse':'expand'));
  window.scrollTo(0,0);
};

const prefs = $('#preferences-form');
const fields = prefs.elements;
let originalSettings, originalRun;
function describeSettings() {
  const n = Number(fields.rounds.value);
  const total = n * Number(fields.focus.value) + (n-1) * Number(fields.short.value) + Number(fields.long.value);
  $('#cycle-info').textContent = n && prefs.querySelector(':invalid') === null
    ? '第 ' + n + ' 轮专注后直接长休，每个大循环共 ' + total + ' 分钟。' : '每个大循环可设置 1 到 20 轮。';
  $('#mode-info').textContent = descriptions[fields.mode.value];
  const t = state.timer;
  const sameRun = originalRun === t.runId;
  $('#apply-block').hidden = !sameRun || t.status === 'idle' || Number(fields[t.phase].value) * 60000 === t.duration;
  const hint = $('#next-cycle');
  hint.textContent = [!sameRun ? '计时阶段已变化，新时长只用于后续阶段。' : '',
    state.cycleRounds && n !== state.cycleRounds ? '本组仍按 ' + state.cycleRounds + ' 轮完成，新轮数从下一组生效。' : ''].join('');
  hint.hidden = !hint.textContent;
  $('#backup-info').textContent = state.backupError ? '备份失败，请在 Mac 版设置中查看数据目录。'
    : '每日自动备份，保留 30 天' + (state.backupDate ? ' · 最近 ' + state.backupDate : '');
}
prefs.oninput = describeSettings;
$('#settings').onclick = () => {
  closeDrawer();
  const s = state.settings;
  originalSettings = {...s};
  originalRun = state.timer.runId;
  for (const key of ['focus','short','long','rounds','mode']) fields[key].value = s[key];
  fields.sound.checked = s.sound;
  fields.applyNow.checked = false;
  describeSettings();
  $('#preferences').showModal();
};
prefs.onsubmit = async e => {
  e.preventDefault();
  const settings = { mode:fields.mode.value, sound:fields.sound.checked };
  for (const key of ['focus','short','long','rounds']) settings[key] = Number(fields[key].value);
  const applyNow = !$('#apply-block').hidden && fields.applyNow.checked;
  for (const key of Object.keys(settings)) if (settings[key] === originalSettings[key]) delete settings[key];
  if (await act({ type:'settings', settings, expected:originalSettings, applyNow, runId:originalRun })) {
    $('#preferences').close();
    toast('设置已保存');
  }
};
$('#exit').onclick = async () => {
  if (!await confirmAction('退出网页版？', '将断开所有网页，Mac 版继续计时。', '保存并退出')) return;
  try {
    const res = await bridge.request('/api/exit', { method:'POST', headers:{ 'Content-Type':'application/json' }, body:'{}' });
    if (res.ok) quit((await res.json()).desktop);
    else toast('未能退出，请重试');
  } catch { if (!stopped) toast('连接已断开'); }
};
$$('.close').forEach(btn => btn.onclick = () => btn.closest('dialog').close());

const menu = $('#menu');
let anchor = null;
function closeMenu(restoreFocus = false) {
  if (anchor) {
    anchor.setAttribute('aria-expanded','false');
    if (restoreFocus) anchor.focus();
  }
  anchor = null;
  menu.hidden = true;
}
function showMenu(button, options) {
  const toggle = button === anchor;
  closeMenu();
  if (toggle) return;
  anchor = button;
  button.setAttribute('aria-expanded','true');
  menu.replaceChildren();
  for (const [text, symbol, fn, disabled] of options) {
    const item = document.createElement('button');
    item.append(icon(symbol), text);
    if (symbol === 'trash' || symbol === 'clear') item.className = 'danger';
    item.disabled = !!disabled;
    item.onclick = () => { closeMenu(true); fn(); };
    menu.append(item);
  }
  const rect = button.getBoundingClientRect();
  menu.hidden = false;
  menu.style.left = Math.max(8, rect.right - menu.offsetWidth) + 'px';
  menu.style.top = (rect.bottom + menu.offsetHeight + 10 < innerHeight
    ? rect.bottom + 5 : Math.max(8, rect.top - menu.offsetHeight - 5)) + 'px';
  menu.querySelector('button:enabled')?.focus({ preventScroll:true });
}
document.addEventListener('pointerdown', e => {
  if (!menu.contains(e.target) && !anchor?.contains(e.target)) closeMenu();
});
document.addEventListener('focusin', e => {
  if (!menu.contains(e.target) && !anchor?.contains(e.target)) closeMenu();
});
window.addEventListener('resize', () => closeMenu());
document.addEventListener('scroll', e => { if (e.target !== menu) closeMenu(); }, true);

const filter = $('#filter');
filter.onchange = () => { renderTasks(); $('#tasks').scrollTop = 0; };

let dragTask;
function wireDrag(item, task, tree) {
  item.draggable = true;
  item.ondragstart = e => {
    dragTask = { id:task.id, revision:state.revision };
    e.dataTransfer.setData('text/plain',task.name);
    e.dataTransfer.effectAllowed = 'move';
    item.classList.add('dragging');
  };
  item.ondragend = () => {
    dragTask = null;
    item.classList.remove('dragging');
    $$('.task[data-drop]').forEach(row=>delete row.dataset.drop);
  };
  item.ondragover = e => {
    if (!dragTask || tree.branch(dragTask.id).includes(task)) return;
    e.preventDefault();
    const rect = item.getBoundingClientRect();
    const y = (e.clientY-rect.top)/rect.height;
    item.dataset.drop = y < .28 ? 'before' : y > .72 ? 'after' : 'inside';
  };
  item.ondragleave = e => { if (!item.contains(e.relatedTarget)) delete item.dataset.drop; };
  item.ondrop = async e => {
    e.preventDefault();
    if (!dragTask || !item.dataset.drop || tree.branch(dragTask.id).includes(task)) return;
    const {id, revision} = dragTask;
    const position = item.dataset.drop;
    delete item.dataset.drop;
    const siblings = tree.under(task.parentId);
    const parentId = position === 'inside' ? task.id : task.parentId ?? null;
    const beforeId = position === 'before' ? task.id :
      position === 'after' ? siblings[siblings.indexOf(task)+1]?.id : undefined;
    if (beforeId !== id && await act({type:'relocate',id,parentId,beforeId},revision)) showTask(id);
  };
}

function renderTasks() {
  closeMenu();
  const tree = taskTree(state.tasks);
  const planned = new Set((state.history[lastDay]?.planned || []).map(p=>p.id));
  const archive = filter.value === 'archive';
  const today = filter.value === 'today';
  const included = new Set();
  for (const item of tree.ordered) {
    if (archive ? item.archived : !item.archived && (!today || planned.has(item.id) || included.has(item.parentId))) included.add(item.id);
  }
  const roots = tree.ordered.filter(t => included.has(t.id) && !included.has(t.parentId));
  const done = roots.filter(t => t.done).length;
  $('#task-count').textContent = done + ' / ' + roots.length;
  $('#task-count').title = '已完成 ' + done + ' 个，共 ' + roots.length + ' 个任务';
  $('#quick-add').hidden = archive;
  $('#empty h3').textContent = archive ? '还没有归档' : today ? '今天还没有计划' : '还没有任务';
  $('#empty p').textContent = archive ? '已完成的任务可以归档到这里' : today ? '直接添加，或从任务菜单加入今天' : '添加一个任务，或直接开始专注';
  $('#empty').hidden = !!roots.length;
  const list = $('#tasks');
  const pos = list.scrollTop;
  const fragment = document.createDocumentFragment();
  const visibleDepth = new Map();
  for (const task of tree.ordered) {
    const { id, name } = task;
    const { index, size, total:leaves, finished, pomos, target, siblings } = tree.info.get(id);
    if (!included.has(id)) continue;
    const nested = included.has(task.parentId);
    if (nested && (!visibleDepth.has(task.parentId) || tree.byId.get(task.parentId).collapsed)) continue;
    const depth = nested ? visibleDepth.get(task.parentId)+1 : 0;
    visibleDepth.set(id,depth);
    const selected = id === state.selectedId;
    const item = document.createElement('li');
    if (!archive && !today) wireDrag(item,task,tree);
    item.dataset.id = id;
    item.className = 'task' + (task.done ? ' done' : '') + (selected ? ' selected' : '')
      + (depth ? ' subtask' : '') + (size > 1 ? ' group' : '');
    item.style.setProperty('--depth', Math.min(depth, 4));
    const main = document.createElement('div');
    main.className = 'task-main';
    const check = document.createElement('input');
    check.type = 'checkbox';
    check.disabled = archive;
    check.checked = task.done;
    check.indeterminate = !!finished && !task.done;
    const path = tree.trail(task);
    const ref = '第' + (index+1) + '项「' + path + '」';
    label(check, '完成任务' + ref);
    check.title = task.done ? '恢复为未完成' : '标为已完成';
    check.onchange = async () => {
      const value = check.checked;
      const revision = state.revision;
      if (size > 1 && !await confirmAction(value ? '完成整组任务？' : '恢复整组任务？',
        '“' + name + '”和下级的 ' + (size-1) + ' 项任务会一起' + (value ? '标为完成。' : '恢复为未完成。'),
        value ? '全部完成' : '全部恢复')) {
        check.checked = task.done;
        check.indeterminate = !!finished && !task.done;
        return;
      }
      if (!await act({ type:'done', id, done:value },revision)) renderTasks();
    };
    const body = document.createElement('div');
    body.className = 'task-body';
    const title = document.createElement('button');
    title.className = 'task-title';
    title.textContent = name;
    title.disabled = task.done;
    title.setAttribute('aria-pressed', selected);
    label(title, (selected ? '取消选中' : '选中专注任务') + ref);
    title.title = path;
    title.onclick = async () => {
      const choice = selected ? null : id;
      if (await act({ type:'select', id:choice }) && state.timer.phase === 'focus' && state.timer.status !== 'idle' && state.timer.owner?.id !== choice)
        toast('新选择从下一轮开始生效');
    };
    if (planned.has(id) && !archive && !today) {
      const badge = icon('calendar');
      badge.classList.add('planned');
      title.prepend(badge);
      title.title += ' · 今日计划';
    }
    if (depth > 4) {
      const level = document.createElement('span');
      level.className = 'depth-label';
      level.textContent = '第 ' + (depth+1) + ' 级';
      body.append(level);
    }
    body.append(title);
    if (size > 1) {
      const fold = document.createElement('button');
      fold.className = 'fold';
      fold.setAttribute('aria-expanded', !task.collapsed);
      label(fold, (task.collapsed ? '展开' : '收起') + path + ' 的小目标，已完成 ' + finished + '/' + leaves);
      const progress = document.createElement('progress');
      progress.max = leaves;
      progress.value = finished;
      progress.setAttribute('aria-label', '小目标进度');
      const hasChildren = tree.under(id).some(t => included.has(t.id));
      fold.disabled = !hasChildren;
      if (hasChildren) fold.append(icon(task.collapsed ? 'right' : 'down'));
      fold.append(progress, '小目标 ' + finished + '/' + leaves);
      fold.onclick = () => act({ type:'fold', id });
      body.append(fold);
    }
    main.append(check,body);
    const total = document.createElement('span');
    total.className = 'task-total';
    const tomato = document.createElement('img');
    tomato.src = '/tomato.svg';
    tomato.alt = '番茄数';
    if (pomos || target) {
      total.append(tomato, pomos + (target ? ' / ' + target : ''));
      total.title = '已完成 ' + pomos + ' 个番茄' + (target ? '，预计 ' + target + ' 个' : '');
    }
    const more = document.createElement('button');
    more.className = 'icon-btn task-more';
    more.append(icon('more'));
    label(more, '管理任务' + ref);
    more.title = '添加小目标、编辑或移动任务';
    more.setAttribute('aria-expanded','false');
    more.onclick = () => showMenu(more, archive ? [
      ['恢复到清单','reset', async () => {
        if (await act({type:'restore',id})) toast('已恢复到全部任务');
      }]
    ] : [
      [planned.has(id)?'移出今日计划':'加入今日计划','calendar', async () => {
        const add = !planned.has(id);
        if (await act({type:'plan',id,planned:add})) toast(add?'已加入今日计划':'已移出今日计划');
      }],
      ['添加小目标','branch', () => batch(task)],
      ['编辑任务','edit', () => edit(task)],
      ['移至其他任务','move', () => relocate(task,tree), size === state.tasks.length],
      ['上移','up', () => act({ type:'move', id, to:index-1 }), index === 0],
      ['下移','down', () => act({ type:'move', id, to:index+1 }), index === siblings-1],
      ...(task.done ? [['归档任务','archive', async () => {
        if (await act({ type:'archive',id })) toast('已归档，进度会保留');
      }]] : []),
      ['删除任务','trash', async () => {
        const revision = state.revision;
        if (size > 1 && !await confirmAction('删除整组任务？','“' + name + '”和下级的 ' + (size-1) + ' 项任务会一起删除。可通过任务菜单撤销。','确认删除')) return;
        if (await act({ type:'delete', id },revision)) toast('任务已删除', true);
      }]
    ]);
    item.append(main, total, more);
    fragment.append(item);
  }
  list.replaceChildren(fragment);
  list.scrollTop = pos;
}

function batch(task) {
  const form = $('#batch-form');
  form.reset();
  form.dataset.parent = task?.id ?? '';
  $('#batch-title').textContent = task ? '添加小目标' : '批量添加任务';
  $('#batch-parent').hidden = !task;
  $('#batch-parent').textContent = task ? taskTree(state.tasks).trail(task) : '';
  $('#batch-label').textContent = task ? '每行一个小目标' : '每行一个任务';
  $('#batch-add').textContent = task ? '添加小目标' : '添加全部任务';
  form.elements.names.placeholder = task ? '梳理思路\n完成初稿\n校对修改' : '阅读论文\n整理实验数据\n撰写文章';
  $('#batch').showModal();
  form.elements.names.focus();
}

function relocate(task,tree) {
  const form = $('#move-form');
  form.dataset.id = task.id;
  $('#move-name').textContent = tree.trail(task);
  const select = form.elements.parent;
  select.replaceChildren(new Option('顶层任务',''));
  const excluded = new Set(tree.branch(task.id));
  for (const candidate of tree.ordered) {
    if (!excluded.has(candidate) && !candidate.archived) select.add(new Option(tree.trail(candidate),candidate.id));
  }
  select.value = task.parentId || '';
  $('#move-dialog').showModal();
}

$('#move-form').onsubmit = async e => {
  e.preventDefault();
  const id = e.target.dataset.id;
  const parentId = e.target.elements.parent.value || null;
  if (await act({ type:'relocate', id, parentId })) {
    $('#move-dialog').close();
    showTask(id);
    toast('已移动任务');
  }
};

function showTask(id) {
  const item = Array.from($('#tasks').children).find(el => el.dataset.id === id);
  item?.scrollIntoView({block:'nearest'});
}

async function undo() {
  if (await act({ type:'undo' })) toast('已恢复删除的任务');
}
$('#undo').onclick = undo;
$('#manage').onclick = e => {
  const done = state.tasks.filter(t => t.done && !t.archived).length;
  showMenu(e.currentTarget, [
    ['批量添加任务','batch', () => batch()],
    ['撤销上次删除','reset',undo,!state.canUndo],
    ['归档已完成任务','archive',async () => {
      const revision = state.revision;
      if (await confirmAction('归档已完成任务？', '隐藏 ' + done + ' 项已完成任务，保留上级进度和番茄数。可以在“已归档”里恢复。', '确认归档')
        && await act({ type:'archiveDone' },revision)) toast('已归档完成的任务');
    },!done]
  ]);
};

async function add(items, parentId = null) {
  if (!await act({ type:'add',items,parentId,today:!parentId && filter.value==='today' })) return false;
  if (filter.value === 'archive') { filter.value = 'all'; renderTasks(); }
  if (!parentId) $('#tasks').scrollTop = $('#tasks').scrollHeight;
  return true;
}
$('#quick-add').onsubmit = async e => {
  e.preventDefault();
  const input = $('#name');
  const name = input.value.trim();
  if (!name) { input.focus(); toast('请输入任务名称'); return; }
  if (await add([{ name }])) {
    input.value = '';
    input.focus();
  }
};
$('#batch-form').onsubmit = async e => {
  e.preventDefault();
  const items = e.target.elements.names.value.split(/\r?\n/).map(n => n.trim()).filter(Boolean).map(name => ({ name }));
  const parentId = e.target.dataset.parent || null;
  if (await add(items, parentId)) {
    $('#batch').close();
    if (parentId) showTask(state.tasks.at(-1).id);
    toast('已添加 ' + items.length + (parentId ? ' 个小目标' : ' 个任务'));
  }
};
const editForm = $('#edit-form');
let editBase;
function edit(task) {
  editBase = {name:task.name,target:task.target};
  editForm.dataset.id = task.id;
  editForm.elements.title.value = task.name;
  editForm.elements.target.value = task.target;
  $('#editor').showModal();
  editForm.elements.title.select();
}
editForm.onsubmit = async e => {
  e.preventDefault();
  if (await act({ type:'edit', id:editForm.dataset.id, expected:editBase, name:editForm.elements.title.value,
    target:Number(editForm.elements.target.value) })) {
    $('#editor').close();
    toast('任务已更新');
  }
};
document.addEventListener('keydown', async e => {
  if (!online || e.metaKey || e.altKey || e.ctrlKey || $('dialog[open]')) return;
  if (document.body.classList.contains('drawer-open')) {
    if (e.key === 'Escape') closeDrawer();
    return;
  }
  if (e.key === 'Escape') {
    if (anchor) closeMenu(true);
    else if (document.body.classList.contains('minimal')) $('#minimal').click();
    else document.activeElement.blur();
    return;
  }
  if (e.target.matches('input,textarea,select') || e.repeat) return;
  if (e.key.toLowerCase() === 'n') {
    e.preventDefault();
    if ($('#home').hidden && !await navigatePage('home')) return;
    if (document.body.classList.contains('minimal')) $('#minimal').click();
    if (filter.value === 'archive') { filter.value='all'; renderTasks(); }
    $('#name').focus();
  } else if (e.code === 'Space' && !e.target.matches('button')) {
    e.preventDefault();
    $('#toggle').click();
  }
});
