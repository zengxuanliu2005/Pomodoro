'use strict';

function calendarDate(date) {
  return [date.getFullYear(),String(date.getMonth()+1).padStart(2,'0'),String(date.getDate()).padStart(2,'0')].join('-');
}

// Only the running portion since the last pause is missing from the ledger.
// Old paused timers have no creditedMs yet. Never include time spent paused.
function focusSpan(timer, now) {
  if (!timer || timer.phase !== 'focus' || timer.status === 'idle') return null;
  const running = timer.status === 'running';
  const end = running ? Math.min(now,timer.deadline) : now;
  const remaining = running ? timer.deadline-end : timer.remaining;
  const elapsed = timer.duration-remaining-(timer.creditedMs || 0);
  return elapsed > 0 ? {start:end-elapsed,end} : null;
}

function completedTasks(day) {
  return (day?.completed || []).filter(item=>item.leaf !== false);
}

function dailyFocus(day, date, timer, now = Date.now()) {
  // Legacy versions kept partial rounds separately. Leave the stored records intact.
  let ms = (day?.focusMs || 0) + (day?.interruptions || []).reduce((n,i)=>n+i.seconds*1000,0);
  const span = focusSpan(timer,now);
  if (span) {
    const start = new Date(date.getFullYear(),date.getMonth(),date.getDate());
    const end = new Date(date.getFullYear(),date.getMonth(),date.getDate()+1);
    ms += Math.max(0, Math.min(+end,span.end)-Math.max(+start,span.start));
  }
  return ms;
}

function minuteLabel(ms) {
  return ms > 0 && ms < 60000 ? '<1' : String(Math.floor(ms/60000));
}

function summarize(history, date, span, timer, now = Date.now()) {
  const first = new Date(date);
  first.setHours(12,0,0,0);
  if (span === 'week') first.setDate(first.getDate() - (first.getDay()+6)%7);
  else first.setDate(1);
  const length = span === 'week' ? 7 : new Date(first.getFullYear(),first.getMonth()+1,0).getDate();
  const days = [];
  let focusMs=0, goals=0;
  for (let i=0; i<length; i++) {
    const d = new Date(first);
    d.setDate(first.getDate()+i);
    const key = calendarDate(d);
    const day = history[key];
    const ms = dailyFocus(day,d,timer,now);
    const completed = completedTasks(day).length;
    goals += completed;
    focusMs += ms;
    days.push({date:d,key,ms,completed});
  }
  return { days, focusMs, minutes:Math.floor(focusMs/60000), goals };
}
if (typeof module !== 'undefined') module.exports = { calendarDate, summarize, focusSpan, dailyFocus, completedTasks, minuteLabel };
