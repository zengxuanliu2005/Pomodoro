'use strict';

// The server and the page use the same flat, ordered list. An iterative walk
// allows any depth and counts each leaf and each focus session exactly once.
function taskTree(tasks) {
  const byId = new Map(tasks.map(t => [t.id, t]));
  const children = new Map([[null, []]]);
  for (const task of tasks) {
    const parent = task.parentId ?? null;
    if (parent && !byId.has(parent)) throw new Error('找不到上级任务');
    if (!children.has(parent)) children.set(parent, []);
    children.get(parent).push(task);
  }
  const under = id => children.get(id ?? null) || [];
  const ordered = [];
  const info = new Map();
  const stack = [];
  function queue(parent, depth, visible) {
    const siblings = under(parent);
    for (let index = siblings.length - 1; index >= 0; index--) {
      stack.push({task:siblings[index], depth, visible, index, siblings:siblings.length});
    }
  }
  queue(null,0,true);
  while (stack.length) {
    const entry = stack.pop();
    entry.start = ordered.length;
    ordered.push(entry.task);
    info.set(entry.task.id,entry);
    queue(entry.task.id,entry.depth+1,entry.visible && !entry.task.collapsed);
  }
  if (ordered.length !== tasks.length) throw new Error('任务层级中有循环或重复 ID');
  for (let i = ordered.length-1; i >= 0; i--) {
    const task = ordered[i];
    const entry = info.get(task.id);
    const kids = under(task.id);
    entry.size = 1;
    entry.total = kids.length ? 0 : 1;
    entry.finished = !kids.length && task.done ? 1 : 0;
    entry.pomos = task.pomos;
    let estimate = 0;
    for (const child of kids) {
      const sub = info.get(child.id);
      entry.size += sub.size;
      entry.total += sub.total;
      entry.finished += sub.finished;
      entry.pomos += sub.pomos;
      estimate += sub.target;
    }
    entry.target = task.target || estimate;
  }
  function branch(id) {
    const item = info.get(id);
    return item ? ordered.slice(item.start,item.start+item.size) : [];
  }
  function trail(task) {
    const parts = [];
    while (task) {
      parts.push(task.name);
      task = byId.get(task.parentId);
    }
    return parts.reverse().join(' › ');
  }
  return { ordered, info, byId, under, branch, trail };
}

if (typeof module !== 'undefined') module.exports = taskTree;
