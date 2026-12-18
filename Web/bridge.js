'use strict';

// The initial fragment is not part of HTTP requests. Clear it before loading
// the rest of the UI. A tab may reload while this particular listener lives.
const bridge = (() => {
  const fresh = location.hash.slice(1);
  if (location.hash) history.replaceState(null, '', location.pathname);
  const key = 'pomodoro-session';
  let token = fresh;
  try {
    if (fresh) sessionStorage.setItem(key,fresh);
    else token = sessionStorage.getItem(key);
  } catch {}
  const controller = new AbortController();
  function request(path, options = {}) {
    return fetch(path,{ ...options, mode:'same-origin', redirect:'error', cache:'no-store',
      credentials:'omit', signal:controller.signal,
      headers: { ...options.headers, Authorization:'Bearer '+token } });
  }
  function close() {
    controller.abort();
    try { sessionStorage.removeItem(key); } catch {}
    token = '';
  }
  async function subscribe() {
    let failures = 0;
    while (!controller.signal.aborted && token) {
      try {
        const res = await request('/api/events');
        if (res.status===403) break;
        if (!res.ok || !res.body) throw new Error();
        const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
        let pending = '';
        for (;;) {
          const {value,done} = await reader.read();
          if (done) break;
          pending += value;
          let boundary;
          while ((boundary=pending.indexOf('\n\n'))>=0) {
            const frame=pending.slice(0,boundary);
            pending=pending.slice(boundary+2);
            const lines=frame.split('\n');
            const data=lines.find(line=>line.startsWith('data: '));
            if (!data) continue;
            const payload=JSON.parse(data.slice(6));
            if (lines.includes('event: exit')) {quit(payload.desktop);return;}
            failures=0;
            connectivity(true);
            receive(payload);
          }
        }
      } catch { /* Do not log headers or user data. */ }
      if (controller.signal.aborted) return;
      connectivity(false,'网页连接中断，正在重连…');
      if (++failures>=5) break;
      await new Promise(resolve=>setTimeout(resolve,1000));
    }
    if (!controller.signal.aborted) {
      close();
      connectivity(false,'网页已断开。请从 Mac 版番茄钟点地球按钮重新打开。');
    }
  }
  return {request,subscribe,close};
})();
