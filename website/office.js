// The four stories share one stage and one clock. Each pose is derived from
// elapsed time so a replay or an interrupted journey leaves no timers behind.
(() => {
  'use strict';
  if (typeof window.makeCourier !== 'function') return;

  const el = id => document.getElementById(id);
  const scene = el('scene');
  const buttons = [...document.querySelectorAll('button[data-story]')];
  const trail = el('trail');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const actors = {};
  for (const kind of ['scarf', 'pony']) {
    actors[kind] = window.makeCourier(el(kind), kind);
  }

  const stories = {
    resume: {
      title: 'Monday, 9:02',
      text: 'On Friday, save the failing input “10x” in a journal entry. On Monday, ask a fresh agent to find the note and rerun the test.',
      link: 'Read Friday’s note', href: 'handoff.html#report', duration: 6100,
      path: 'M148 245 C263 266 94 346 221 412',
      landmarks: ['desk', 'book'], draw: resume
    },
    reuse: {
      title: 'Try it on the cart',
      text: 'A search bug taught you to try letters in number fields. Save that check as a skill and use it on a shopping cart, too.',
      link: 'See the review skill', href: 'how-it-works.html#skills', duration: 6300,
      path: 'M151 247 C151 345 323 348 263 250',
      landmarks: ['desk', 'shelf'], draw: reuse
    },
    switch: {
      title: 'A different agent',
      text: 'Choose another installed agent in your launcher. The new session can use the same skill files. Its chat starts fresh.',
      link: 'Explore the launchers', href: 'how-it-works.html#launchers', duration: 5000,
      path: 'M269 316 Q197 346 167 251',
      landmarks: ['desk'], draw: swap
    },
    team: {
      title: 'A shared checklist',
      text: 'Join the team’s review topic. Your next session can use its checklist alongside your own skills, straight from the shared folder.',
      link: 'Explore topics', href: 'how-it-works.html#topics', duration: 4900,
      path: 'M262 239 C307 355 96 366 144 248',
      landmarks: ['shelf', 'desk'], draw: team
    }
  };

  const clamp = x => Math.max(0, Math.min(1, x));
  const ramp = (t, a, b) => clamp((t - a) / (b - a));
  function ease(t, a, b) {
    const v = ramp(t, a, b);
    return v * v * (3 - 2 * v);
  }
  const mix = (a, b, t) => a + (b - a) * t;
  let length, start, elapsed, current, frame;

  function place(id, x, y, angle = 0, opacity = 1, scale = 1) {
    const node = el(id);
    node.setAttribute('transform', 'translate(' + x + ' ' + y + ') rotate(' + angle + ') scale(' + scale + ')');
    node.setAttribute('opacity', opacity);
  }
  const ticketText = el('ticket').querySelector('text');
  function label(node, text) {
    if (node.textContent !== text) node.textContent = text;
  }
  function tag(text, x, y, opacity = 1) {
    label(ticketText, text);
    place('ticket', x, y, -3, opacity);
  }
  function celebrate(t, x, y) {
    const u = ease(t, .87, .95);
    place('rays', x, y, 15, u, .72 + u * .28);
  }

  function move(kind, t, from, to, reverse, face, reach, carry = 0, opacity = 1) {
    // Ease in and out briefly, then cruise. Step phase follows distance.
    const time = ramp(t, from, to);
    const u = .65 * time + .35 * ease(time, 0, 1);
    const d = length * (reverse ? 1 - u : u);
    const p = trail.getPointAtLength(d);
    const walk = Math.min(1, time * 10, (1 - time) * 10);
    const blink = Math.max(0, 1 - Math.abs((t * 3.5 + (kind === 'pony' ? .3 : 0)) % 1 - .6) * 24);
    el(kind).setAttribute('opacity', opacity);
    actors[kind]({x: p.x, y: p.y, face, scale: .96, phase: d / 38 * Math.PI * 2,
      walk, reach, carry, blink});
    return p;
  }
  function card(x, y, opacity, angle) {
    place('card', x, y, angle, opacity, .9);
  }

  function direction(returning) {
    const start = returning ? 'url(#arrow)' : 'none';
    if (trail.getAttribute('marker-start') === start) return;
    trail.setAttribute('marker-start', start);
    trail.setAttribute('marker-end', returning ? 'none' : 'url(#arrow)');
  }
  function resume(t) {
    const monday = t >= .5;
    // The note stays on the page during the change of shifts.
    const deposit = ease(t, .334, .407);
    const collect = ease(t, .596, .655);
    label(el('beat'), monday ? stories.resume.title : 'Friday, 5:14');
    direction(monday);
    move('scarf', t, .02, .29, false, 1, ease(t, .28, .35), 1 - ease(t, .324, .345), 1 - ease(t, .402, .461));
    place('entry', mix(259, 311, deposit), mix(370, 387, deposit) - 10 * Math.sin(deposit * Math.PI),
      mix(-8, 8, deposit), ease(t, .324, .345), .86);
    move('pony', t, .667, .952, true, t < .647 ? 1 : -1,
      ease(t, .545, .598) * (1 - ease(t, .61, .67)) + ease(t, .949, .994), collect, ease(t, .535, .593));
    if (monday) {
      tag('search.test.js', 97, 54, ease(t, .86, .97));
      celebrate(t, 106, 103);
    }
  }
  function reuse(t) {
    const back = t >= .5;
    direction(back);
    label(el('beat'), back ? stories.reuse.title : 'Save a check');
    const p = back
      ? move('scarf', t, .61, .88, true, -1, ease(t, .87, .94))
      : move('scarf', t, .07, .36, false, 1, ease(t, .34, .4));
    tag(back ? 'Cart' : 'Search', 94, 53, Math.abs(1 - 2 * ease(t, .43, .57)));
    const shelve = ease(t, .37, .45) - ease(t, .53, .61);
    const apply = ease(t, .89, .98);
    card(mix(mix(p.x + (back ? -29 : 30), 310, shelve), 76, apply),
      mix(mix(p.y - 41, 130, shelve), 148, apply), 1, -7 + 15 * shelve);
    celebrate(t, 106, 103);
  }
  function swap(t) {
    label(el('beat'), t < .48 ? 'One set of skills' : stories.switch.title);
    const change = ease(t, .39, .58);
    move('scarf', t, .06, .42, true, 1, 0, 0, 1 - ease(t, .32, .43));
    move('pony', t, .55, .9, false, -1, ease(t, .89, .97), 0, ease(t, .5, .61));
    tag(t < .49 ? 'Codex' : 'Copilot', 99, 54, Math.abs(1 - change * 2));
    card(71, 150, 1, -7);
    celebrate(t, 106, 103);
  }
  function team(t) {
    label(el('beat'), t < .42 ? 'Join a topic' : stories.team.title);
    const p = move('pony', t, .25, .86, false, t < .16 ? 1 : -1,
      1 - ease(t, .13, .25) + ease(t, .87, .96));
    const pickup = ease(t, .065, .23);
    const deliver = ease(t, .87, .97);
    card(mix(mix(307, p.x + mix(27, -28, ease(t, .12, .23)), pickup), 76, deliver),
      mix(mix(129, p.y - 44, pickup), 148, deliver), 1, 6 - 14 * pickup);
    tag('Review', 312, 62);
    celebrate(t, 106, 103);
  }

  function paint(ms) {
    if (ms === 0 || ms === current.duration) {
      for (const id of ['scarf', 'pony', 'entry', 'card', 'ticket', 'rays']) el(id).setAttribute('opacity', 0);
    }
    current.draw(clamp(ms / current.duration));
  }
  function setState(state) {
    scene.dataset.state = state;
    const paused = state === 'paused';
    el('pause').hidden = state === 'finished';
    el('pause').title = paused ? 'Continue' : 'Pause';
    el('pause').setAttribute('aria-label', paused ? 'Continue animation' : 'Pause animation');
    el('pause').querySelector('path').setAttribute('d', paused ? 'M6 4L20 12 6 20Z' : 'M8 5v14M16 5v14');
  }
  function finish() {
    cancelAnimationFrame(frame);
    paint(current.duration);
    setState('finished');
  }
  function tick(now) {
    elapsed = Math.max(0, now - start);
    if (elapsed >= current.duration) return finish();
    paint(elapsed);
    frame = requestAnimationFrame(tick);
  }
  function play(offset) {
    cancelAnimationFrame(frame);
    elapsed = offset;
    start = performance.now() - offset;
    setState('playing');
    paint(offset);
    frame = requestAnimationFrame(tick);
  }
  function select(key) {
    current = stories[key];
    scene.dataset.story = key;
    for (const b of buttons) b.setAttribute('aria-pressed', b.dataset.story === key);
    el('outcome').querySelector('p').textContent = current.text;
    const link = el('outcome').querySelector('a');
    link.href = current.href;
    link.textContent = current.link;
    el('shelf').textContent = key === 'reuse' ? 'Skills' : 'Topics';
    el('desk').textContent = key === 'switch' ? 'Your ECC folder' : 'Project';
    el('desk').setAttribute('x', key === 'switch' ? 75 : 57);
    for (const id of ['desk', 'shelf', 'book']) el(id).classList.toggle('lit',current.landmarks.includes(id));
    trail.setAttribute('d', current.path);
    trail.setAttribute('marker-start', 'none');
    trail.setAttribute('marker-end', 'url(#arrow)');
    length = trail.getTotalLength();
    if (reduced.matches) finish();
    else play(0);
  }
  function pause() {
    cancelAnimationFrame(frame);
    setState('paused');
  }
  for (const b of buttons) b.addEventListener('click', () => select(b.dataset.story));
  el('pause').addEventListener('click', () => scene.dataset.state === 'playing' ? pause() : play(elapsed));
  el('replay').addEventListener('click', () => reduced.matches ? finish() : play(0));
  reduced.addEventListener('change', () => { if (reduced.matches) finish(); });
  let resumeOnReturn = false;
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      resumeOnReturn = scene.dataset.state === 'playing';
      if (resumeOnReturn) pause();
    } else if (resumeOnReturn && scene.dataset.state === 'paused') {
      play(elapsed);
    }
  });
  select('resume');
  scene.classList.add('ready');
  document.querySelector('.transcript').hidden = true;
  document.querySelector('.choices').hidden = false;
  document.querySelector('.reading').hidden = false;
})();
