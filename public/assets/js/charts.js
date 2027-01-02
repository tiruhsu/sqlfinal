import { esc } from './ui.js';

export function renderBarChart(items) {
  if (!items || items.length === 0) {
    return '<div class="empty-state">尚無年度設備購入資料</div>';
  }
  const maxVal = Math.max(...items.map(i => i.value), 1);
  let maxIdx = 0;
  items.forEach((it, idx) => { if (it.value >= items[maxIdx].value) maxIdx = idx; });

  const w = 520;
  const h = 220;
  const padL = 36;
  const padB = 30;
  const padT = 26;
  const plotW = w - padL - 16;
  const plotH = h - padT - padB;
  const step = plotW / items.length;
  const barW = Math.min(34, step * 0.42);

  const bars = items.map((item, idx) => {
    const bh = Math.max(8, (item.value / maxVal) * plotH);
    const x = padL + idx * step + (step - barW) / 2;
    const y = padT + plotH - bh;
    const isTop = idx === maxIdx;
    const fill = isTop ? 'url(#barHi)' : 'url(#barNorm)';
    const stroke = isTop ? 'rgba(233,213,255,0.85)' : 'none';
    return `
      <g>
        <rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${barW.toFixed(1)}" height="${bh.toFixed(1)}"
              rx="${(barW / 2).toFixed(1)}" fill="${fill}" stroke="${stroke}" stroke-width="${isTop ? 1.5 : 0}" />
        <text x="${(x + barW / 2).toFixed(1)}" y="${(h - 10).toFixed(1)}" text-anchor="middle"
              fill="#9ca3af" font-size="11">${esc(item.label)}</text>
        ${isTop ? `
          <g transform="translate(${Math.min(w - 110, x + barW + 8).toFixed(1)}, ${Math.max(18, y + 6).toFixed(1)})">
            <rect x="0" y="0" width="96" height="38" rx="10" fill="#1e1e24" stroke="rgba(255,255,255,0.14)" />
            <circle cx="14" cy="14" r="3.5" fill="#c084fc" />
            <text x="24" y="18" fill="#f3f4f6" font-size="12" font-weight="700">${item.value} 件</text>
            <text x="12" y="32" fill="#9ca3af" font-size="10">${esc(item.label)} 年購入</text>
          </g>` : ''}
      </g>
    `;
  }).join('');

  return `
    <svg viewBox="0 0 ${w} ${h}" width="100%" style="display:block;overflow:visible;">
      <defs>
        <linearGradient id="barNorm" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stop-color="#a855f7" stop-opacity="0.72" />
          <stop offset="100%" stop-color="#a855f7" stop-opacity="0.06" />
        </linearGradient>
        <linearGradient id="barHi" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stop-color="#f0abfc" stop-opacity="1" />
          <stop offset="60%" stop-color="#a855f7" stop-opacity="0.82" />
          <stop offset="100%" stop-color="#7e22ce" stop-opacity="0.25" />
        </linearGradient>
      </defs>
      <text x="8" y="${padT + 6}" fill="#6b7280" font-size="11">${maxVal}</text>
      <text x="8" y="${padT + plotH / 2 + 4}" fill="#6b7280" font-size="11">${Math.round(maxVal / 2)}</text>
      <text x="8" y="${padT + plotH}" fill="#6b7280" font-size="11">0</text>
      ${bars}
    </svg>
  `;
}

export function renderDonutChart(items) {
  if (!items || items.length === 0) {
    return '<div class="empty-state">尚無單位設備分布資料</div>';
  }
  const total = items.reduce((s, i) => s + i.value, 0) || 1;
  const colors = ['#a3e635', '#d8b4fe', '#64748b', '#38bdf8', '#fbbf24'];
  const cx = 110, cy = 105, r = 68;
  const circumference = 2 * Math.PI * r;
  let offset = 0;

  const slices = items.map((item, idx) => {
    const pct = item.value / total;
    const len = pct * circumference;
    const dash = `${len.toFixed(2)} ${(circumference - len).toFixed(2)}`;
    const seg = `<circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="${colors[idx % colors.length]}"
      stroke-width="26" stroke-dasharray="${dash}" stroke-dashoffset="${(-offset).toFixed(2)}"
      transform="rotate(-90 ${cx} ${cy})" />`;
    offset += len;
    return seg;
  }).join('');

  const legend = items.map((item, idx) => {
    const pct = Math.round((item.value / total) * 100);
    return `
      <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;font-size:12.5px;margin-bottom:6px;">
        <span style="display:flex;align-items:center;gap:6px;color:#d1d5db;">
          <span style="width:9px;height:9px;border-radius:50%;background:${colors[idx % colors.length]};display:inline-block;"></span>
          ${esc(item.label)}
        </span>
        <span style="color:#9ca3af;font-weight:600;">${pct}% (${item.value})</span>
      </div>
    `;
  }).join('');

  return `
    <div style="display:flex;flex-direction:column;align-items:center;gap:12px;">
      <svg viewBox="0 0 220 210" width="210" height="200">
        <circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="rgba(255,255,255,0.06)" stroke-width="26" />
        ${slices}
        <text x="${cx}" y="${cy - 2}" text-anchor="middle" fill="#f3f4f6" font-size="22" font-weight="700">${total}</text>
        <text x="${cx}" y="${cy + 16}" text-anchor="middle" fill="#9ca3af" font-size="11">總設備數</text>
      </svg>
      <div style="width:100%;">${legend}</div>
    </div>
  `;
}
