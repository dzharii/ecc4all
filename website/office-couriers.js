// Original paper couriers. The origin is the planted foot. The parcel is
// outside the mirrored drawing so that its handwriting always reads forward.
(() => {
  'use strict';
  const ns = 'http://www.w3.org/2000/svg';
  const portrait = {
    scarf: {
      hair: 'M-23-8 -34-15 -27-16 -38-25 -30-25 -37-35 -27-33 -31-45 -20-41 -22-53 -9-47 -5-61 3-49 Q11-58 22-55 L15-48 30-46 24-42 36-34 27-33 32-23 24-25 18-33 17-24 11-32 0-22 3-33 -11-22 -9-30 -17-17 -17-10Z',
      detail: '<path d="M-27-33l10 5m-7-11 7 5m3-8 3 8m8-14-1 8m14-4-6 6m17-1-7 2M-31-23l8 5" stroke="#f4ebd8" stroke-width=".9" fill="none"/>'
    },
    pony: {
      hair: 'M-26-12Q-37-25-26-40Q-13-59 9-51Q29-46 30-23Q21-25 16-35L18-23 5-33 5-24 -2-30 -10-23 -13-16 -19-20 -18-8Z',
      detail: '<path d="M-24-26Q-23-40-10-46M-18-30Q-16-38-9-41M-5-46Q-4-37 1-33M5-46Q11-38 17-36M9-46Q19-41 22-35" fill="none" stroke="#827c72" stroke-width=".95"/>'
    }
  };

  window.makeCourier = function makeCourier(parent, kind) {
    const dark = kind === 'scarf';
    const id = 'pencil-' + kind;
    const paper = '#fffdf6';
    const ink = '#403c37';
    const add = (target, name, attrs = {}) => {
      const node = document.createElementNS(ns, name);
      for (const [k,v] of Object.entries(attrs)) node.setAttribute(k, v);
      target.appendChild(node);
      return node;
    };
    const joint = (node, transform) => node.setAttribute('transform', transform);
    const hatch = add(add(parent, 'defs'), 'pattern', {
      id, patternUnits:'userSpaceOnUse',width:3.1,height:7,patternTransform:'rotate(31)'
    });
    add(hatch,'path',{d:'M1 0L.5 7',stroke:dark?'#d1c9b9':'#615b53','stroke-width':.75,opacity:.74});
    const root = add(parent,'g',{'stroke-linecap':'round','stroke-linejoin':'round',fill:paper,stroke:ink,'stroke-width':1.65});
    const hair = portrait[kind];
    root.innerHTML = `
      <g fill="none" stroke-width=".85" opacity=".47">
        <path d="M-24 1 19 0M-17 2 27 0M-12 3 15 2M-26 0-6-1"/>
      </g>
      <g data-part="direction">
        <g data-part="leg0"><path d="M-4 0 4 0 3 9 7 13 5 15H-4Z" fill="#a19a8e"/><path d="M-4 8H3"/></g>
        <g data-part="leg1"><path d="M-4 0 4 0 3 9 8 13 7 15H-4Z"/><path d="M-4 8H3"/></g>
        <g data-part="body">
          <g data-part="tail">
            ${dark ? `<path d="M-10-27Q-23-33-33-26T-56-23Q-44-9-31-17L-12-20Z" fill="#ccc4b6"/>
            <path d="M-11-23Q-24-27-31-16Q-36-7-45-5Q-31-2-21-14L-9-19Z" fill="#e5dfd2"/>
            <path d="M-47-20Q-37-17-25-25M-34-12-23-21" fill="none" stroke-width=".8"/>` : ''}
          </g>
          <g data-part="far"><path d="M1-4Q10-5 16-1L19 2 16 6 0 5Z" fill="#ded8c9"/><path d="M12-3 11 5"/></g>
          <path d="M-12-24Q0-29 11-25L16-1Q1 3-17 0Z" fill="${dark?paper:'#e6e0d6'}"/>
          <path d="M-14-6Q-4-3 15-5M7-23 5-4" stroke-width="1.1" fill="none"/>
          <path d="M-9-25Q-6-15 4-12L10-19 7-27Z" fill="#827c73"/>
          <path d="M-14-27Q-4-23 11-26L13-21Q4-15-16-21Z" fill="${dark?'#928b81':paper}"/>
          <path d="M10-22-9-6" stroke-width="3.5"/><path d="M10-22-9-6" stroke="#e4dcce" stroke-width="1.45"/>
          <g data-part="bag">
            <path d="M-20-12 -5-13 -4-1 -20 1Z" fill="#e7dfd1"/>
            <path d="M-21-13 -5-14 -4-8 -12-5 -21-7Z"/><path d="M-13-8h3v4h-3Z" stroke-width="1"/>
          </g>
          <g data-part="head">
            ${!dark ? `<g data-part="hair">
              <path d="M-20-39Q-28-60-47-50Q-60-44-50-23Q-47-15-56-11Q-37-9-37-28Q-37-44-23-35Z" fill="#e1dacd"/>
              <path d="M-26-44Q-48-51-44-28Q-42-19-49-16M-37-48Q-54-51-50-32" fill="none" stroke-width="1.1"/>
              <path d="M-30-46Q-28-52-22-48L-18-40 -26-34Z" fill="#776e63"/>
            </g>` : ''}
            <path d="M-26-28Q-27-47-3-47Q25-49 26-26L26-14Q26-2 10 1Q-14 4-23-11Z"/>
            <path d="${hair.hair}" fill="${dark?'#635f58':'#e4ded2'}"/>
            <path d="${hair.hair}" fill="url(#${id})" stroke-width=".65"/>
            ${hair.detail}
            <path d="M-13-16Q-21-21-21-14Q-20-8-14-9" stroke-width="1.4"/>
            <g data-part="eyes" fill="#332f2c" stroke="none"><ellipse cx="3" cy="0" rx="1.95" ry="3.3"/><ellipse cx="20" cy="-.5" rx="1.72" ry="3.15"/></g>
            <path d="M9-9Q12-5 15-9" stroke-width="1.5" fill="none"/>
            <path d="M-8-11l-2 3m6-3-2 3m29-4-1 2" opacity=".57" stroke-width=".95"/>
          </g>
          <g data-part="arm"><path d="M-4-4Q6-8 16-4L18 3Q7 8-3 4"/><path d="M12-5 14 4M16-3Q24-6 23 1Q22 5 17 3Z"/></g>
        </g>
      </g>
      <g data-part="letter">
        <path d="M-18-12 17-13 19 12-18 13Z"/>
        <text x="0" y="5" text-anchor="middle" stroke="none" fill="#423d34" font-size="17" font-family="Caveat,serif" font-weight="700">10x</text>
      </g>`;
    const parts = Object.fromEntries([...root.querySelectorAll('[data-part]')].map(n=>[n.dataset.part,n]));
    return ({x,y,scale,face,phase,walk,reach,carry,blink}) => {
      const swing = Math.sin(phase) * walk;
      const bounce = Math.abs(swing) * 2.1;
      const lift = -15 - bounce + reach * 1.5;
      const hold = Math.max(carry,reach);
      joint(root, 'translate('+x+' '+y+') scale('+scale+')');
      joint(parts.direction, 'scale('+face+' 1)');
      for (let i=0;i<2;i++) {
        const side = i ? 1 : -1;
        const step = side * swing * 8;
        const rise = Math.max(0,side * Math.cos(phase)) * 5 * walk;
        joint(parts['leg'+i], 'translate('+(side*6+step*.32)+' '+(-15-rise)+') rotate('+(-step*2.7)+')');
      }
      joint(parts.body,'translate(0 '+lift+') rotate('+(reach*12 + walk*4 - swing*2)+')');
      joint(parts.head,'translate('+(reach*1.5)+' -25) rotate('+(swing*3-reach*4)+')');
      joint(parts.eyes,'translate(0 -16) scale(1 '+(1-.91*blink)+')');
      joint(parts.bag,'rotate('+(swing*12)+' -11 -11)');
      joint(parts.tail,'rotate('+(walk*9 + swing*7)+' -11 -25)');
      if (parts.hair) joint(parts.hair,'rotate('+(swing*9-walk*6)+' -22 -40)');
      joint(parts.arm, 'translate(-7 -17) rotate('+((67+swing*39)*(1-hold)-hold*15)+')');
      joint(parts.far, 'translate(9 -18) rotate('+((62-swing*36)*(1-hold)-hold*16)+')');
      joint(parts.letter, 'translate('+(face*(30+reach*5))+' '+(lift-22+reach*5)+') rotate('+(face*(-5+swing*3))+')');
      parts.letter.setAttribute('opacity',carry);
    };
  };
})();
