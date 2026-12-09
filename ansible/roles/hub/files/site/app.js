"use strict";

const REFRESH_MS = 60000;
const STALE_MS = 15 * 60 * 1000;
const SVG_NS = "http://www.w3.org/2000/svg";

const ICON_PATHS = {
  host: ["M4 5h16v6H4z", "M4 13h16v6H4z", "M8 8h.01", "M8 16h.01"],
  pulse: ["M3 12h4l3-7 4 14 3-7h4"],
  sparkle: ["M12 3l2.2 4.8L19 10l-4.8 2.2L12 17l-2.2-4.8L5 10l4.8-2.2z"],
  link: ["M10 13a5 5 0 0 0 7.07 0l2.83-2.83a5 5 0 0 0-7.07-7.07L11 4.93", "M14 11a5 5 0 0 0-7.07 0L4.1 13.83a5 5 0 0 0 7.07 7.07L13 19.07"],
  services: ["M3 4h18v6H3z", "M3 14h18v6H3z", "M7 7h.01", "M7 17h.01"],
  storage: ["M4 6a8 3 0 1 0 16 0a8 3 0 1 0 -16 0", "M4 6v6c0 1.66 3.58 3 8 3s8-1.34 8-3V6", "M4 12v6c0 1.66 3.58 3 8 3s8-1.34 8-3v-6"],
  jobs: ["M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0 -18", "M12 7v5l3 2"],
  ci: ["M6 6a2.5 2.5 0 1 0 0 .01", "M18 18a2.5 2.5 0 1 0 0 .01", "M6 18a2.5 2.5 0 1 0 0 .01", "M6 8.5v7", "M8.5 18h7"],
  backups: ["M12 3l7 3v6c0 4.5-3 7.8-7 9-4-1.2-7-4.5-7-9V6z", "M9.5 12.2l1.8 1.8 3.5-3.8"],
  heart: ["M12 20s-7-4.4-9-8.5C1.5 8.5 3.6 5 7 5c2 0 3.5 1 5 2.8C13.5 6 15 5 17 5c3.4 0 5.5 3.5 4 6.5C19 15.6 12 20 12 20z"],
  alert: ["M12 3L2 20h20z", "M12 9v5", "M12 17h.01"],
};

let lastData = null;
let skillQuery = "";
const detailsState = new Map();

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined && text !== null) node.textContent = String(text);
  return node;
}

function clear(node) {
  while (node.firstChild) node.removeChild(node.firstChild);
}

function svgIcon(name, className, size = 15) {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("width", String(size));
  svg.setAttribute("height", String(size));
  svg.setAttribute("fill", "none");
  svg.setAttribute("stroke", "currentColor");
  svg.setAttribute("stroke-width", "1.9");
  svg.setAttribute("stroke-linecap", "round");
  svg.setAttribute("stroke-linejoin", "round");
  svg.setAttribute("aria-hidden", "true");
  if (className) svg.setAttribute("class", className);
  for (const d of ICON_PATHS[name] || []) {
    const p = document.createElementNS(SVG_NS, "path");
    p.setAttribute("d", d);
    svg.appendChild(p);
  }
  return svg;
}

function makePanelHead(iconName, title, rightNode) {
  const head = el("div", "panel-head");
  const left = el("div", "panel-title-wrap");
  left.appendChild(svgIcon(iconName, "title-icon", 15));
  left.appendChild(el("h2", "panel-title", title));
  head.appendChild(left);
  if (rightNode) head.appendChild(rightNode);
  return head;
}

function makeDot(tone) {
  return el("span", `dot ${tone || ""}`.trim());
}

function makeBar(pct, tone) {
  const p = el("progress", `bar ${tone || ""}`.trim());
  p.max = 100;
  p.value = Math.max(0, Math.min(100, Number(pct) || 0));
  return p;
}

function fmtGiB(bytes) {
  if (bytes === null || bytes === undefined || Number.isNaN(Number(bytes))) return "--";
  const b = Number(bytes);
  if (b >= 1024 ** 3) return `${(b / 1024 ** 3).toFixed(1)} GiB`;
  if (b >= 1024 ** 2) return `${(b / 1024 ** 2).toFixed(1)} MiB`;
  return `${(b / 1024).toFixed(0)} KiB`;
}

function fmtUptime(sec) {
  if (!sec && sec !== 0) return "--";
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  if (d > 0) return `${d}d ${h}h`;
  if (h > 0) return `${h}h ${m}m`;
  return `${m}m`;
}

function relTime(iso) {
  if (!iso) return "--";
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return iso;
  const diffS = Math.round((Date.now() - t) / 1000);
  const absS = Math.abs(diffS);
  let label;
  if (absS < 60) label = `${absS}s`;
  else if (absS < 3600) label = `${Math.round(absS / 60)} min`;
  else if (absS < 86400) label = `${(absS / 3600).toFixed(1)} h`;
  else label = `${Math.round(absS / 86400)} d`;
  return diffS >= 0 ? `${label} ago` : `in ${label}`;
}

function timeSpan(iso, fallback = "--") {
  const span = el("span", null, iso ? relTime(iso) : fallback);
  if (iso) span.title = iso;
  return span;
}

function shortTime(iso) {
  if (!iso) return "--:--:--";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "--:--:--";
  return d.toTimeString().slice(0, 8);
}

function pctTone(pct, warnAt = 75, badAt = 90) {
  if (pct >= badAt) return "bad";
  if (pct >= warnAt) return "warn";
  return "good";
}

function isContainerUp(c) {
  return c.state === "running" && c.health !== "unhealthy";
}

function isHttpUrl(url) {
  return typeof url === "string" && (url.startsWith("https://") || url.startsWith("http://"));
}

function makeExtLink(className, text, url) {
  const a = el("a", className, text);
  if (isHttpUrl(url)) {
    a.href = url;
    a.target = "_blank";
    a.rel = "noopener noreferrer";
  }
  return a;
}

function containerTone(c) {
  if (c.state !== "running") return "bad";
  if (c.health === "unhealthy") return "bad";
  if (c.health === "starting") return "warn";
  return "good";
}

function backupTone(ageH) {
  if (ageH === null || ageH === undefined) return "bad";
  if (ageH < 30) return "good";
  if (ageH < 50) return "warn";
  return "bad";
}

function renderTitleBar(data, isStale) {
  const hostEl = document.getElementById("title-host");
  const staleEl = document.getElementById("stale-chip");
  const pcEl = document.getElementById("pc-chip");
  const updEl = document.getElementById("updated-at");

  staleEl.classList.toggle("hidden", !isStale);
  if (!data) {
    hostEl.textContent = "";
    updEl.textContent = "No data";
    return;
  }

  hostEl.textContent = data.host?.hostname || "";
  const online = Boolean(data.pc?.online);
  pcEl.textContent = `PC 🎮 ${online ? "online" : "offline"}`;
  pcEl.className = `chip ${online ? "chip-good" : "chip-muted"}`;
  if (data.pc?.checked_at) pcEl.title = data.pc.checked_at;

  updEl.textContent = `Updated ${relTime(data.generated_at)}`;
  updEl.title = data.generated_at || "";
}

function renderOverview(data) {
  const hostPanel = document.getElementById("ov-host");
  const sumPanel = document.getElementById("ov-summary");
  const quotaPanel = document.getElementById("ov-quota");
  const linksPanel = document.getElementById("ov-links");

  clear(hostPanel);
  const h = data.host || {};
  const mem = h.mem || {};
  const memPct = mem.total ? Math.round((mem.used / mem.total) * 100) : 0;
  hostPanel.appendChild(makePanelHead("host", "Host", el("span", "panel-meta", h.hostname || "")));

  const kv = el("div", "kv-list");
  const rows = [
    ["CPU", `${h.cpu_pct ?? "--"}% (${h.cpu_count ?? "?"}c)`],
    ["Temp", h.temp_c !== null && h.temp_c !== undefined ? `${h.temp_c} °C` : "--"],
    ["Load", Array.isArray(h.load) ? h.load.map((n) => Number(n).toFixed(2)).join(" / ") : "--"],
    ["Uptime", fmtUptime(h.uptime_s)],
  ];
  for (const [k, v] of rows) {
    const r = el("div", "kv-row");
    r.appendChild(el("span", "kv-k", k));
    r.appendChild(el("span", "kv-v", v));
    kv.appendChild(r);
  }
  const memBlock = el("div", "bar-block");
  const memHead = el("div", "bar-head");
  memHead.appendChild(el("span", "kv-k", "Memory"));
  memHead.appendChild(el("span", "kv-v", `${fmtGiB(mem.used)} / ${fmtGiB(mem.total)} (${memPct}%)`));
  memBlock.appendChild(memHead);
  memBlock.appendChild(makeBar(memPct, pctTone(memPct, 80, 92)));
  kv.appendChild(memBlock);
  hostPanel.appendChild(kv);

  const guests = el("div", "guests-wrap");
  for (const g of h.guests || []) {
    const chip = el("span", "chip");
    chip.appendChild(makeDot(g.status === "running" ? "good" : "muted"));
    chip.appendChild(el("span", null, `${g.name} (${g.vmid})`));
    guests.appendChild(chip);
  }
  if ((h.guests || []).length) hostPanel.appendChild(guests);

  clear(sumPanel);
  const ctrs = data.services?.containers || [];
  const upCount = ctrs.filter(isContainerUp).length;
  const downCount = ctrs.length - upCount;
  const urls = data.services?.urls || [];
  const urlsOk = urls.filter((u) => u.ok).length;
  const bks = data.backups?.items || [];
  const bksOk = bks.filter((b) => b.ok).length;
  const activeJobs = (data.cron || []).filter((j) => j.enabled && j.state !== "paused");
  const jobsOk = activeJobs.filter((j) => j.last_status === "ok" && !j.failure_streak).length;

  sumPanel.appendChild(makePanelHead("pulse", "Session Status"));
  const grid = el("div", "tile-grid-2");

  const upTile = el("div", "tile stat-tile");
  const upLeft = el("div");
  upLeft.appendChild(el("div", "stat-num good", upCount));
  upLeft.appendChild(el("div", "stat-label", "Containers Up"));
  upTile.appendChild(upLeft);
  upTile.appendChild(svgIcon("heart", "stat-icon good", 16));
  grid.appendChild(upTile);

  const downTile = el("div", "tile stat-tile");
  const downLeft = el("div");
  downLeft.appendChild(el("div", `stat-num ${downCount ? "bad" : "muted"}`, downCount));
  downLeft.appendChild(el("div", "stat-label", "Containers Down"));
  downTile.appendChild(downLeft);
  downTile.appendChild(svgIcon("alert", `stat-icon ${downCount ? "bad" : "muted"}`, 16));
  grid.appendChild(downTile);

  sumPanel.appendChild(grid);
  sumPanel.appendChild(el("div", "divider"));
  const sumKv = el("div", "kv-list");
  for (const [k, v] of [
    ["URLs passing", `${urlsOk} / ${urls.length}`],
    ["Backups healthy", `${bksOk} / ${bks.length}`],
    ["Jobs ok", `${jobsOk} / ${activeJobs.length}`],
  ]) {
    const r = el("div", "kv-row");
    r.appendChild(el("span", "kv-k", k));
    r.appendChild(el("span", "kv-v", v));
    sumKv.appendChild(r);
  }
  sumPanel.appendChild(sumKv);

  clear(quotaPanel);
  quotaPanel.appendChild(makePanelHead("sparkle", "AI Quota", timeSpan(data.quota?.fetched_at)));
  const qList = el("div", "kv-list");
  for (const q of data.quota?.rows || []) {
    const block = el("div", "bar-block");
    const head = el("div", "bar-head");
    const plan = String(q.plan || "").trim();
    const label = String(q.label || "");
    const hasPrefix = !plan || label.startsWith(plan) || /^(Claude|GPT)/i.test(label);
    head.appendChild(el("span", null, hasPrefix ? label : `${plan} · ${label}`));
    const right = el("span", "muted");
    right.appendChild(el("span", pctTone(q.used_pct, 70, 90), `${q.used_pct}%`));
    if (q.resets_at) {
      right.appendChild(el("span", null, " · "));
      right.appendChild(timeSpan(q.resets_at));
    }
    head.appendChild(right);
    block.appendChild(head);
    block.appendChild(makeBar(q.used_pct, pctTone(q.used_pct, 70, 90)));
    qList.appendChild(block);
  }
  if (!(data.quota?.rows || []).length) qList.appendChild(el("div", "muted", "No quota data"));
  quotaPanel.appendChild(qList);

  clear(linksPanel);
  linksPanel.appendChild(makePanelHead("link", "Links"));
  const lGrid = el("div", "links-grid");
  for (const lnk of data.links || []) {
    lGrid.appendChild(makeExtLink("link-tile", lnk.name, lnk.url));
  }
  linksPanel.appendChild(lGrid);
}

function renderServices(data) {
  const sec = document.getElementById("sec-services");
  clear(sec);
  const ctrs = data.services?.containers || [];
  const urls = data.services?.urls || [];
  sec.appendChild(makePanelHead("services", "Services", el("span", "panel-meta", `${ctrs.length} containers · ${urls.length} URLs`)));

  const byCt = new Map();
  for (const c of ctrs) {
    const key = c.ct || "host";
    if (!byCt.has(key)) byCt.set(key, []);
    byCt.get(key).push(c);
  }

  for (const [ct, list] of byCt) {
    const running = list.filter(isContainerUp).length;
    const sub = el("div", "sub-heading");
    sub.appendChild(el("span", null, ct));
    sub.appendChild(el("span", null, `${running}/${list.length} up`));
    sec.appendChild(sub);

    const grid = el("div", "tile-grid-auto");
    for (const c of list) {
      const row = el("div", "item-row");
      const main = el("div", "item-main");
      main.appendChild(makeDot(containerTone(c)));
      const info = el("div", "item-text");
      const nm = el("div", "item-name", c.name);
      nm.title = `${c.image}\n${c.status}`;
      const st = el("div", "item-sub", c.status || c.state);
      info.appendChild(nm);
      info.appendChild(st);
      main.appendChild(info);
      row.appendChild(main);
      grid.appendChild(row);
    }
    sec.appendChild(grid);
  }

  if (urls.length) {
    const sub = el("div", "sub-heading");
    sub.appendChild(el("span", null, "Endpoints"));
    sub.appendChild(el("span", null, `${urls.filter((u) => u.ok).length}/${urls.length} ok`));
    sec.appendChild(sub);

    const list = el("div", "row-list");
    for (const u of urls) {
      const row = el("div", "item-row");
      const left = el("div", "item-main");
      left.appendChild(makeDot(u.ok ? "good" : "bad"));
      left.appendChild(makeExtLink("item-name", u.name, u.url));
      left.appendChild(el("span", "badge", u.scope || "public"));
      row.appendChild(left);

      const right = el("div", "item-right");
      right.appendChild(el("span", u.ok ? "good" : "bad", u.code ?? "err"));
      right.appendChild(el("span", "muted", `${u.ms} ms`));
      row.appendChild(right);
      list.appendChild(row);
    }
    sec.appendChild(list);
  }
}

function renderStorage(data) {
  const sec = document.getElementById("sec-storage");
  clear(sec);
  const st = data.storage || {};
  sec.appendChild(makePanelHead("storage", "Storage"));

  sec.appendChild(el("div", "sub-heading", "Disks & Partitions"));
  const diskGrid = el("div", "row-list");
  for (const d of st.disks || []) {
    const tile = el("div", "tile");
    const head = el("div", "kv-row");
    const title = el("span", "item-name", `${d.name}${d.model ? ` · ${d.model}` : ""}`);
    const meta = el("span", "muted", `${fmtGiB(d.size)} · ${d.rota ? "HDD" : "SSD"}`);
    head.appendChild(title);
    head.appendChild(meta);
    tile.appendChild(head);

    if ((d.parts || []).length) {
      const tree = el("div", "tree-parts");
      for (const p of d.parts) {
        const pr = el("div", "tree-part");
        pr.appendChild(el("span", null, `${p.name} (${p.fstype || "raw"}${p.mount ? ` · ${p.mount}` : ""})`));
        pr.appendChild(el("span", null, fmtGiB(p.size)));
        tree.appendChild(pr);
      }
      tile.appendChild(tree);
    }
    diskGrid.appendChild(tile);
  }
  sec.appendChild(diskGrid);

  sec.appendChild(el("div", "sub-heading", "Storage Pools"));
  const poolGrid = el("div", "tile-grid-2");
  for (const p of st.pvesm || []) {
    const tile = el("div", "tile bar-block");
    const head = el("div", "bar-head");
    head.appendChild(el("span", "item-name", `${p.name} (${p.type})`));
    head.appendChild(el("span", pctTone(p.pct), `${p.pct}%`));
    tile.appendChild(head);
    tile.appendChild(makeBar(p.pct, pctTone(p.pct)));
    tile.appendChild(el("div", "item-sub", `${fmtGiB(p.used)} used / ${fmtGiB(p.total)} (${p.status})`));
    poolGrid.appendChild(tile);
  }
  sec.appendChild(poolGrid);

  const guestMap = new Map((data.host?.guests || []).map((g) => [g.vmid, g.name]));
  const lvs = st.lvs || [];
  if (lvs.length) {
    sec.appendChild(el("div", "sub-heading", "Thin Volumes"));
    const lvGrid = el("div", "tile-grid-auto");
    for (const lv of lvs) {
      const tile = el("div", "tile bar-block");
      const who = lv.vmid ? `${guestMap.get(lv.vmid) || `CT ${lv.vmid}`} · ${lv.lv}` : lv.lv;
      const head = el("div", "bar-head");
      const nameEl = el("span", "item-name", who);
      nameEl.title = `${lv.vg}/${lv.lv}`;
      head.appendChild(nameEl);
      head.appendChild(el("span", "muted", fmtGiB(lv.size)));
      tile.appendChild(head);
      if (lv.data_pct !== null && lv.data_pct !== undefined) {
        tile.appendChild(makeBar(lv.data_pct, pctTone(lv.data_pct)));
        tile.appendChild(el("div", "item-sub", `${lv.data_pct}% allocated`));
      } else {
        tile.appendChild(el("div", "item-sub", lv.pool ? `pool: ${lv.pool}` : lv.vg));
      }
      lvGrid.appendChild(tile);
    }
    sec.appendChild(lvGrid);
  }
}

function renderSkillsList(all) {
  const body = document.getElementById("skills-body");
  if (!body) return;
  clear(body);
  const q = skillQuery.trim().toLowerCase();
  const filtered = (all || []).filter((s) =>
    !q || `${s.name} ${s.category} ${s.description}`.toLowerCase().includes(q)
  );
  const groups = new Map();
  for (const s of filtered) {
    const cat = s.category || "general";
    if (!groups.has(cat)) groups.set(cat, []);
    groups.get(cat).push(s);
  }
  for (const [cat, items] of groups) {
    const sub = el("div", "sub-heading");
    sub.appendChild(el("span", null, cat));
    sub.appendChild(el("span", null, `${items.length}`));
    body.appendChild(sub);

    const grid = el("div", "tile-grid-auto");
    for (const s of items) {
      const tile = el("div", "tile");
      tile.appendChild(el("div", "item-name", s.name));
      tile.appendChild(el("div", "item-sub", s.description || "No description"));
      grid.appendChild(tile);
    }
    body.appendChild(grid);
  }
  if (!filtered.length) body.appendChild(el("div", "muted", "No matching skills"));
}

function renderSkills(data) {
  const sec = document.getElementById("sec-skills");
  const all = data.skills || [];
  let meta = document.getElementById("skills-meta");
  if (!meta) {
    clear(sec);
    meta = el("span", "panel-meta");
    meta.id = "skills-meta";
    const search = el("input", "input-compact");
    search.id = "skills-search";
    search.type = "search";
    search.placeholder = "Search skills";
    search.value = skillQuery;
    search.setAttribute("aria-label", "Search skills");
    search.addEventListener("input", () => {
      skillQuery = search.value;
      renderSkillsList(lastData?.skills || []);
    });

    const right = el("div", "log-controls");
    right.appendChild(meta);
    right.appendChild(search);
    sec.appendChild(makePanelHead("sparkle", "Skills", right));

    const body = el("div");
    body.id = "skills-body";
    sec.appendChild(body);
  }
  meta.textContent = `${all.length} total`;
  renderSkillsList(all);
}

function renderJobs(data) {
  const sec = document.getElementById("sec-jobs");
  for (const d of sec.querySelectorAll("details[id]")) {
    detailsState.set(d.id, d.open);
  }
  clear(sec);
  const jobs = data.cron || [];
  const active = jobs.filter((j) => j.enabled && j.state !== "paused");
  const paused = jobs.filter((j) => !j.enabled || j.state === "paused");
  sec.appendChild(makePanelHead("jobs", "Jobs", el("span", "panel-meta", `${active.length} active`)));

  const buildTable = (rows, mutedRows) => {
    const tbl = el("table", "tbl");
    const thead = el("thead");
    const hr = el("tr");
    for (const h of ["Job", "Schedule", "Last Run", "Status"]) hr.appendChild(el("th", null, h));
    thead.appendChild(hr);
    tbl.appendChild(thead);

    const tbody = el("tbody");
    for (const j of rows) {
      const tr = el("tr", mutedRows ? "job-paused" : "");
      const tdName = el("td", null, j.name);
      const tdSched = el("td", "muted", j.schedule || "--");
      const tdLast = el("td");
      tdLast.appendChild(timeSpan(j.last_run_at));
      const tdSt = el("td");
      const tone = mutedRows ? "" : (j.last_status === "ok" && !j.failure_streak ? "good" : (j.last_status ? "bad" : "warn"));
      tdSt.appendChild(makeDot(tone));
      tdSt.appendChild(el("span", "muted", ` ${j.last_status || j.state || "--"}`));
      tr.append(tdName, tdSched, tdLast, tdSt);
      tbody.appendChild(tr);
    }
    tbl.appendChild(tbody);
    return tbl;
  };

  if (active.length) sec.appendChild(buildTable(active, false));
  else sec.appendChild(el("div", "muted", "No active cron jobs"));

  if (paused.length) {
    const det = el("details", "fold");
    det.id = "jobs-paused";
    det.open = Boolean(detailsState.get(det.id));
    det.addEventListener("toggle", () => {
      detailsState.set(det.id, det.open);
    });
    det.appendChild(el("summary", null, `Paused jobs (${paused.length})`));
    det.appendChild(buildTable(paused, true));
    sec.appendChild(det);
  }
}

function renderCI(data) {
  const sec = document.getElementById("sec-ci");
  clear(sec);
  const repos = data.github?.repos || [];
  sec.appendChild(makePanelHead("ci", "CI", timeSpan(data.github?.fetched_at)));

  if (!repos.length) {
    sec.appendChild(el("div", "muted", "No workflow runs found"));
    return;
  }

  const list = el("div", "row-list");
  for (const r of repos) {
    const row = el("div", "item-row");
    const left = el("div", "item-main");
    const tone = r.conclusion === "success" ? "good" : (r.conclusion === "failure" || r.conclusion === "cancelled" ? "bad" : "warn");
    left.appendChild(makeDot(tone));
    left.appendChild(makeExtLink("item-name", r.repo, r.run_url || r.url));
    left.appendChild(el("span", "badge", r.branch || "main"));
    left.appendChild(el("span", "item-sub", r.workflow || ""));
    row.appendChild(left);

    const right = el("div", "item-right");
    right.appendChild(el("span", tone, r.conclusion || r.status || "--"));
    right.appendChild(timeSpan(r.updated_at));
    row.appendChild(right);
    list.appendChild(row);
  }
  sec.appendChild(list);
}

function renderBackups(data) {
  const sec = document.getElementById("sec-backups");
  clear(sec);
  const items = data.backups?.items || [];
  sec.appendChild(makePanelHead("backups", "Backups"));

  const list = el("div", "row-list");
  for (const b of items) {
    const row = el("div", "item-row");
    const tone = b.ok ? "good" : "bad";
    const ageTone = backupTone(b.age_h);
    const left = el("div", "item-main");
    left.appendChild(makeDot(tone));
    const info = el("div", "item-text");
    info.appendChild(el("div", "item-name", b.name));
    info.appendChild(el("div", "item-sub", `${b.newest || "--"}${b.size ? ` · ${fmtGiB(b.size)}` : ""}`));
    left.appendChild(info);
    row.appendChild(left);

    const right = el("div", "item-right");
    const ageEl = el("span", ageTone, b.age_h !== undefined ? `${b.age_h} h ago` : "--");
    if (b.newest_at) ageEl.title = b.newest_at;
    const offEl = el("span", "badge", "off-site: ");
    offEl.appendChild(el("span", b.offsite ? "good" : "bad", b.offsite ? "yes" : "no"));
    if (b.offsite_at) offEl.title = b.offsite_at;
    right.appendChild(ageEl);
    right.appendChild(offEl);
    row.appendChild(right);
    list.appendChild(row);
  }

  const restic = data.backups?.restic;
  if (restic?.configured) {
    const row = el("div", "item-row");
    const left = el("div", "item-main");
    left.appendChild(makeDot(restic.ok ? "good" : "bad"));
    const info = el("div", "item-text");
    info.appendChild(el("div", "item-name", "Restic"));
    const subEl = el("div", "item-sub", restic.last_ok ? `last ok ${relTime(restic.last_ok)}` : "no successful run");
    if (restic.last_ok) subEl.title = restic.last_ok;
    info.appendChild(subEl);
    left.appendChild(info);
    row.appendChild(left);

    const right = el("div", "item-right");
    const runEl = timeSpan(restic.last_run);
    runEl.className = restic.ok ? "muted" : "bad";
    right.appendChild(runEl);
    const resLabel = restic.result || (restic.ok ? "OK" : "FAIL");
    const resTone = restic.result === "OK" && restic.ok ? "good" : "bad";
    right.appendChild(el("span", resTone, resLabel));
    row.appendChild(right);
    list.appendChild(row);
  }
  sec.appendChild(list);

  if (restic && !restic.configured && restic.note) {
    sec.appendChild(el("div", "restic-note", `Restic: ${restic.note}`));
  }
}

function buildProblems(data) {
  const problems = [];
  const genT = shortTime(data.generated_at);

  for (const err of data.collector?.errors || []) {
    problems.push({ kind: "collector", tone: "warn", time: genT, msg: `Collector: ${err}` });
  }
  for (const c of data.services?.containers || []) {
    if (!isContainerUp(c)) {
      problems.push({ kind: "service", tone: "bad", time: genT, msg: `${c.ct}/${c.name}: ${c.status || c.state}` });
    }
  }
  for (const u of data.services?.urls || []) {
    if (!u.ok) {
      problems.push({ kind: "service", tone: "bad", time: genT, msg: `URL down: ${u.name} (${u.code ?? "timeout"})` });
    }
  }
  for (const j of data.cron || []) {
    if (j.enabled && j.state !== "paused" && ((j.last_status && j.last_status !== "ok") || j.failure_streak > 0)) {
      problems.push({ kind: "job", tone: "bad", time: shortTime(j.last_run_at), msg: `Job failed: ${j.name} (${j.last_status || "error"})` });
    }
  }
  for (const r of data.github?.repos || []) {
    if (r.conclusion && r.conclusion !== "success" && r.conclusion !== "skipped") {
      problems.push({ kind: "ci", tone: "bad", time: shortTime(r.updated_at), msg: `CI ${r.conclusion}: ${r.repo} (${r.workflow || "workflow"})` });
    }
  }
  for (const b of data.backups?.items || []) {
    if (b.age_h >= 30 || !b.ok) {
      const tone = backupTone(b.age_h);
      problems.push({ kind: "backup", tone: tone === "good" ? "warn" : tone, time: shortTime(b.newest_at), msg: `Backup ${b.name}: ${b.age_h} h old${b.offsite ? "" : ", no off-site"}` });
    }
  }
  return problems;
}

function renderLog(data) {
  const list = document.getElementById("log-list");
  clear(list);
  if (!data) {
    const row = el("div", "log-entry");
    row.appendChild(makeDot("warn"));
    row.appendChild(el("span", "log-msg", "Waiting for data.json..."));
    list.appendChild(row);
    return;
  }

  const q = document.getElementById("log-search").value.trim().toLowerCase();
  const kind = document.getElementById("log-filter").value;
  const problems = buildProblems(data).filter((p) =>
    (kind === "all" || p.kind === kind) && (!q || p.msg.toLowerCase().includes(q))
  );

  if (!problems.length) {
    const row = el("div", "log-entry");
    row.appendChild(makeDot("good"));
    row.appendChild(el("span", "log-time", shortTime(data.generated_at)));
    row.appendChild(el("span", "log-msg", "All quiet in the homelab"));
    list.appendChild(row);
    return;
  }

  for (const p of problems) {
    const row = el("div", "log-entry");
    row.appendChild(el("span", "log-time", p.time));
    row.appendChild(makeDot(p.tone));
    row.appendChild(el("span", "log-msg", p.msg));
    list.appendChild(row);
  }
}

function renderAll(data, isStale) {
  renderTitleBar(data, isStale);
  if (!data) {
    renderLog(null);
    return;
  }
  renderOverview(data);
  renderServices(data);
  renderStorage(data);
  renderSkills(data);
  renderJobs(data);
  renderCI(data);
  renderBackups(data);
  renderLog(data);
}

async function fetchData() {
  try {
    const resp = await fetch("data.json", { cache: "no-store" });
    if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
    const data = await resp.json();
    lastData = data;
    const genMs = Date.parse(data.generated_at);
    const isStale = Number.isNaN(genMs) || (Date.now() - genMs) > STALE_MS;
    renderAll(data, isStale);
  } catch (_err) {
    renderAll(lastData, true);
  }
}

function setupNav() {
  const buttons = document.querySelectorAll(".nav-btn");
  for (const btn of buttons) {
    btn.addEventListener("click", () => {
      for (const b of buttons) b.classList.remove("active");
      btn.classList.add("active");
      const target = document.getElementById(btn.dataset.target);
      if (target) target.scrollIntoView({ behavior: "smooth", block: "start" });
    });
  }
  document.getElementById("log-search").addEventListener("input", () => renderLog(lastData));
  document.getElementById("log-filter").addEventListener("change", () => renderLog(lastData));
}

setupNav();
fetchData();
setInterval(fetchData, REFRESH_MS);
