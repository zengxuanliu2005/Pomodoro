'use strict';

const calendarPage = $('#calendar');
const noteForm = $('#note-form');
const noteInput = noteForm.elements.note;
const eventForm = $('#event-form');
let chosen, originalNote, editingEvent, view = 'calendar', savingNote = false;
let reportPeriod = 'week';
const pages = {home:'专注首页',calendar:'进展日历',dashboard:'数据看板'};

function element(tag, cls, text) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text != null) node.textContent = text;
  return node;
}

function clockTime(ms) {
  const d = new Date(ms);
  return [d.getHours(),d.getMinutes()].map(n=>String(n).padStart(2,'0')).join(':');
}

function dateTitle(date) {
  return (date.getMonth()+1) + '月' + date.getDate() + '日';
}

function dateButton(date, row) {
  const iso = calendarDate(date);
  const button = element('button','day');
  const head = element('span','day-number',date.getDate());
  const goals = completedTasks(row);
  const events = [...(row.events || [])].sort((a,b)=>a.time.localeCompare(b.time));
  const ms = dailyFocus(row,date,state.timer,Date.now()+offset);
  const minutes = minuteLabel(ms);
  const labels = [iso];
  button.setAttribute('aria-pressed',calendarDate(chosen) === iso);
  if (iso === calendarDate(new Date())) button.setAttribute('aria-current','date');
  if (row.note) {
    head.append(element('i','memo-dot'));
    labels.push('有备注');
  }
  if (ms) {
    const work = element('span','work',minutes + '分');
    head.append(work);
    labels.push('专注 ' + minutes + ' 分钟');
  }
  button.append(head);
  function mark(kind, symbol, name, count) {
    const badge = element('span','marker ' + kind);
    badge.append(icon(symbol),element('span','preview',name));
    if (count > 1) badge.append(element('span','more-count','+' + (count-1)));
    button.append(badge);
  }
  if (goals.length) {
    const first = goals[0];
    mark('goal','check',first.name.split(' › ').at(-1),goals.length);
    labels.push('已完成 ' + goals.map(g=>g.name).join('、'));
  }
  if (events.length) {
    mark('event','event',events[0].title,events.length);
    labels.push('事件 ' + events.map(e=>[e.time,e.title].filter(Boolean).join(' ')).join('、'));
  }
  if (row.planned?.length && !goals.length && !events.length) {
    const badge = element('span','marker plan');
    badge.append(icon('calendar'),element('span','preview','计划 ' + row.planned.length));
    button.append(badge);
    labels.push('计划 '+row.planned.length+' 项');
  }
  label(button,labels.join('，'));
  button.onclick = () => chooseDate(date, 'calendar', true);
  return button;
}

function renderMonth() {
  const year = chosen.getFullYear(), month = chosen.getMonth();
  const first = new Date(year,month,1);
  const length = new Date(year,month+1,0).getDate();
  $('#month-label').textContent = year + ' 年 ' + (month+1) + ' 月';
  const grid = document.createDocumentFragment();
  for (let i=1; i<=length; i++) {
    const date = new Date(year,month,i,12);
    const button = dateButton(date, state.history[calendarDate(date)] || {});
    if (i === 1) button.style.gridColumnStart = (first.getDay()+6)%7+1;
    grid.append(button);
  }
  $('#days').replaceChildren(grid);
}

function renderReport() {
  const {days,focusMs,goals} = summarize(state.history,chosen,view,state.timer,Date.now()+offset);
  const weekly = view === 'week';
  $('#month-label').textContent = weekly ? days[0].date.getFullYear() + ' 年 ' + dateTitle(days[0].date) + ' – ' + dateTitle(days.at(-1).date) :
    chosen.getFullYear() + ' 年 ' + (chosen.getMonth()+1) + ' 月';
  const report = $('#report');
  const metrics = element('div','report-metrics');
  for (const [name,value,symbol] of [['专注时长（分钟）',minuteLabel(focusMs),'clock'],['完成任务（项）',goals,'check']]) {
    const metric = element('div');
    const caption = element('span','',name);
    caption.prepend(icon(symbol));
    metric.append(caption,element('strong','',value));
    metrics.append(metric);
  }
  function trend(tasks) {
    const chart = element('div','bars' + (weekly ? ' weekly' : ''));
    const value = d => tasks ? d.completed : d.ms;
    const max = Math.max(...days.map(value),1);
    for (const d of days) {
      const {date,key,ms,completed} = d;
      const button = element('button');
      const showTick = weekly || date.getDate()===1 || date.getDate()%5===0;
      label(button,key+'，专注 '+minuteLabel(ms)+' 分钟，完成 '+completed+' 项，查看日历');
      if (key===calendarDate(new Date())) button.setAttribute('aria-current','date');
      const bar = element('span','bar');
      bar.style.height = Math.max(value(d) ? 4 : 2,value(d)/max*132)+'px';
      bar.classList.toggle('no-data',!value(d));
      if (weekly) button.append(element('span','bar-value',tasks ? completed : minuteLabel(ms)));
      button.append(bar,element('span','bar-label',showTick ? weekly ? '周' + '一二三四五六日'[(date.getDay()+6)%7] : date.getDate() : ''));
      button.onclick = () => navigatePage('calendar',date,true);
      chart.append(button);
    }
    const section = element('section',tasks ? 'trend task-trend':'trend');
    const heading = element('div','row');
    heading.append(element('h2','',tasks?'每日完成任务（项）':'每日专注（分钟）'),
      element('p','report-foot',tasks ? '父任务不重复计数':'不含休息和暂停时间'));
    section.append(heading,chart);
    return section;
  }
  report.replaceChildren(metrics,trend(false),trend(true));
}

function iconButton(symbol,text,handler) {
  const button = element('button','icon-btn');
  button.append(icon(symbol));
  label(button,text);
  button.onclick = handler;
  return button;
}

function renderDay() {
  const data = state.history[calendarDate(chosen)] || {};
  $('#day-title').textContent = dateTitle(chosen)+' 周'+'日一二三四五六'[chosen.getDay()];
  const ms = dailyFocus(data,chosen,state.timer,Date.now()+offset);
  const completed=completedTasks(data);
  $('#day-summary').textContent = '专注 '+minuteLabel(ms)+' 分钟 · 完成 '+completed.length+' 项任务';
  const items = $('#day-items');
  const entries = [];
  for (const event of data.events || []) {
    entries.push({kind:'event',symbol:'event',name:event.title, time:event.time, event});
  }
  for (const item of completed) {
    entries.push({kind:'goal',symbol:'check',name:item.name,time:clockTime(item.time),description:'已完成'});
  }
  const finished = new Set((data.completed || []).map(c=>c.id));
  for (const plan of data.planned || []) {
    if (!finished.has(plan.id)) entries.push({kind:'plan',symbol:'calendar',name:plan.name,time:'',description:'当日计划'});
  }
  const content = document.createDocumentFragment();
  for (const item of entries.sort((a,b)=>a.time.localeCompare(b.time))) {
    const line = element('div','record '+item.kind);
    const body = element('div','record-body');
    const meta = element('div','record-meta');
    meta.append(element('span','',item.time || (item.event?'全天':'')),element('span','',item.description || '事件'));
    const name = element('div','record-name',item.name);
    body.append(meta,name);
    if (item.event) {
      const event = item.event;
      const tools = element('div','event-tools');
      tools.append(iconButton('edit','编辑事件「'+event.title+'」',()=>editEvent(event)),
        iconButton('trash','删除事件「'+event.title+'」',async()=>{
          const date = calendarDate(chosen);
          if (await confirmAction('删除事件？','将删除“' + event.title + '”及其详情。','确认删除')) {
            await act({type:'deleteEvent',id:event.id,date,expected:event.version});
          }
        }));
      meta.append(tools);
      if (event.detail) body.append(element('p','event-detail',event.detail));
    }
    line.append(icon(item.symbol),body);
    content.append(line);
  }
  if (!entries.length) content.append(element('p','hint',ms ? '当天没有任务或事件。':'这一天还没有记录。'));
  items.replaceChildren(content);
  if (noteInput.value === originalNote && originalNote !== (data.note || '')) {
    originalNote = data.note || '';
    noteInput.value = originalNote;
  }
}

function refreshCalendar() {
  const isMonth = view === 'calendar';
  const weekly = view === 'week';
  label($('#prev-month'),weekly ? '上一周' : '上个月');
  label($('#next-month'),weekly ? '下一周' : '下个月');
  $('#back-today').textContent = isMonth ? '今天' : weekly ? '本周' : '本月';
  $('.views').hidden = isMonth;
  $('.journal').hidden = !isMonth;
  $$('[data-view]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.view===view));
  $('#month-view').hidden = !isMonth;
  $('#report').hidden = isMonth;
  if (isMonth) { renderMonth(); renderDay(); }
  else renderReport();
}

function editEvent(event) {
  editingEvent = event;
  $('#event-title').textContent = event ? '编辑事件' : '记录事件';
  $('#event-date').textContent = calendarDate(chosen);
  eventForm.elements.title.value = event?.title || '';
  eventForm.elements.time.value = event?.time || '';
  eventForm.elements.detail.value = event?.detail || '';
  $('#event-dialog').showModal();
  eventForm.elements.title.focus();
}
$('#add-event').onclick = () => editEvent(null);
eventForm.onsubmit = async e => {
  e.preventDefault();
  const { title,time,detail } = eventForm.elements;
  if (await act({type:'event',id:editingEvent?.id,expected:editingEvent?.version,date:calendarDate(chosen),
    title:title.value,time:time.value,detail:detail.value})) {
    $('#event-dialog').close();
    $('#day-items').scrollTop = 0;
  }
};

async function saveNote() {
  if (noteInput.value === originalNote) return true;
  const date = calendarDate(chosen);
  const expected = state.history[date]?.note || '';
  if (expected !== originalNote) {
    if (!await confirmAction('该日备注有更新','另一个页面修改了这天的备注。要用当前内容覆盖吗？','覆盖备注')) return false;
  }
  const text = noteInput.value;
  if (!await act({type:'note',date,note:text,expected})) return false;
  originalNote = text.trim();
  if (noteInput.value !== text) return false;
  noteInput.value = originalNote;
  $('#note-status').textContent = '已保存';
  return true;
}

function requestedPage() {
  const key = window.location.hash.slice(1);
  return Object.hasOwn(pages,key) ? key : 'home';
}

function pageUrl(page) {
  return page === 'home' ? location.pathname : '#' + page;
}

async function navigatePage(page, date=chosen || new Date(), reveal=false, push=true) {
  if (!state || !online || savingNote) return false;
  closeDrawer();
  closeMenu();
  savingNote = true;
  try {
    const current = document.body.dataset.page;
    if (current === 'calendar' && !await saveNote()) return false;
    if (document.body.classList.contains('minimal')) $('#minimal').click();
    if (current !== page && push) history.pushState(null,'',pageUrl(page));
    document.body.dataset.page = page;
    $('#page-title').textContent = pages[page];
    $('#home').hidden = page !== 'home';
    $('#minimal').hidden = page !== 'home';
    calendarPage.hidden = page === 'home';
    $('#mini-clock').hidden = $('#header-timer').hidden = page === 'home';
    for (const button of $$('.sections button')) {
      if (button.dataset.page === page) button.setAttribute('aria-current','page');
      else button.removeAttribute('aria-current');
    }
    if (current !== page) window.scrollTo(0,0);
    if (page === 'home') return true;
    chosen = date;
    view = page === 'calendar' ? 'calendar' : reportPeriod;
    originalNote = state.history[calendarDate(date)]?.note || '';
    noteInput.value = originalNote;
    $('#note-status').textContent = '';
    refreshCalendar();
    $('.journal').scrollTop = 0;
    if (!reveal) $('.month-grid').scrollTop = 0;
    if (reveal && matchMedia('(max-width: 800px)').matches) {
      $('.journal').scrollIntoView({block:'start'});
    }
    return true;
  } finally { savingNote = false; }
}

function chooseDate(date,nextView=view,reveal=false) {
  if (nextView !== 'calendar') reportPeriod = nextView;
  return navigatePage(nextView==='calendar' ? 'calendar' : 'dashboard',date,reveal);
}

for (const button of $$('.sections button')) {
  button.onclick = () => navigatePage(button.dataset.page);
}
$('#header-timer').onclick = $('#mini-home').onclick = () => navigatePage('home');
window.addEventListener('popstate',async () => {
  if ($('dialog[open]') || !await navigatePage(requestedPage(),chosen || new Date(),false,false)) {
    history.replaceState(null,'',pageUrl(document.body.dataset.page));
  }
});
let initialized = false;
function updatePage() {
  if (!initialized) {
    initialized = true;
    if (requestedPage() !== 'home') navigatePage(requestedPage(),new Date(),false,false);
  } else if (!calendarPage.hidden) refreshCalendar();
}
document.addEventListener('pomodoro:state',updatePage);
document.addEventListener('pomodoro:time',()=>{if (chosen && !calendarPage.hidden) refreshCalendar()});
if (state) updatePage();

function shiftMonth(step) {
  const next = new Date(chosen);
  if (view === 'week') next.setDate(next.getDate()+step*7);
  else {
    const m = chosen.getMonth()+step;
    next.setFullYear(chosen.getFullYear(),m,Math.min(chosen.getDate(),new Date(chosen.getFullYear(),m+1,0).getDate()));
  }
  chooseDate(next);
}
$('#open-calendar').onclick = () => chooseDate(new Date(),'calendar');
$('#back-today').onclick = () => chooseDate(new Date());
$('#prev-month').onclick = () => shiftMonth(-1);
$('#next-month').onclick = () => shiftMonth(1);
$$('[data-view]').forEach(button=>button.onclick=()=>chooseDate(chosen,button.dataset.view));
noteInput.oninput = () => {
  $('#note-status').textContent = noteInput.value === originalNote ? '' : '切换日期或页面时保存';
};
noteForm.onsubmit = async e => {
  e.preventDefault();
  if (savingNote) return;
  savingNote = true;
  try {
    if (await saveNote()) $('#note-status').textContent = '已保存';
  } finally { savingNote = false; }
};
