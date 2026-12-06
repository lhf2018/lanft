(function () {
  "use strict";

  var POLL_MS = 900;
  var THEME_KEY = "lanft.theme";

  var state = {
    data: null,
    selectedPeerId: null,
    files: [],
    sending: false,
    sendMode: "file",
    lockedPeerId: null,
    detailId: null,
    inboxOfferId: null,
    inboxSaveDir: "",
    inboxCooldown: 0,
    offline: false,
    speedHistory: Object.create(null),
    sendPeersSig: "",
    lastFocus: null
  };

  function $(id) { return document.getElementById(id); }

  function api(path, opts) {
    opts = opts || {};
    if (!opts.cache) opts.cache = "no-store";
    return fetch(path, opts).then(function (res) {
      var ct = res.headers.get("content-type") || "";
      var body;
      if (ct.indexOf("application/json") >= 0) {
        body = res.json().catch(function () { return null; });
      } else {
        body = res.text();
      }
      return body.then(function (v) {
        if (!res.ok) {
          var msg = "";
          if (v && typeof v === "object") msg = v.error || v.message || "";
          else if (typeof v === "string") msg = v.trim();
          throw new Error(msg || res.statusText || ("HTTP " + res.status));
        }
        return v;
      });
    });
  }

  function fmtBytes(n) {
    if (n === null || n === undefined || isNaN(Number(n))) return "—";
    var x = Number(n);
    if (x < 0) x = 0;
    var u = ["B", "KB", "MB", "GB", "TB"];
    var i = 0;
    while (x >= 1024 && i < u.length - 1) { x /= 1024; i++; }
    return (i === 0 ? Math.round(x) : x.toFixed(1)) + " " + u[i];
  }

  function fmtSpeed(bps) {
    if (!bps || bps <= 0) return "—";
    return fmtBytes(bps) + "/s";
  }

  function pctOf(t) {
    if (t.status === "done") return 100;
    if (!t.total) return 0;
    var p = Math.floor((Number(t.done) || 0) * 100 / Number(t.total));
    return Math.max(0, Math.min(100, p));
  }

  function extOf(name) {
    var base = String(name || "");
    var dot = base.lastIndexOf(".");
    if (dot <= 0 || dot === base.length - 1) return "FILE";
    return base.slice(dot + 1).toUpperCase().slice(0, 4);
  }

  function pad2(n) {
    n = String(n);
    return n.length < 2 ? "0" + n : n;
  }

  function fmtTime(ts) {
    if (!ts) return "—";
    var d = new Date(ts);
    if (isNaN(d.getTime())) return "—";
    var now = new Date();
    var hm = pad2(d.getHours()) + ":" + pad2(d.getMinutes()) + ":" + pad2(d.getSeconds());
    if (d.toDateString() === now.toDateString()) return hm;
    return pad2(d.getMonth() + 1) + "-" + pad2(d.getDate()) + " " + hm;
  }

  function fmtEta(t) {
    if (t.status === "done") return "已完成";
    if (!t.total || !t.bytesPerSec || t.bytesPerSec <= 0) return "—";
    var left = Math.max(0, t.total - (t.done || 0));
    var s = Math.ceil(left / t.bytesPerSec);
    if (s < 60) return s + " 秒";
    var m = Math.floor(s / 60);
    if (m < 60) return m + " 分 " + (s % 60) + " 秒";
    return Math.floor(m / 60) + " 时 " + (m % 60) + " 分";
  }

  function platformLabel(platform) {
    var p = String(platform || "").toLowerCase();
    if (p === "darwin" || p === "macos" || p.indexOf("mac") >= 0) return "macOS";
    if (p === "windows" || p === "win") return "Windows";
    if (p === "linux") return "Linux";
    if (p === "ios" || p === "iphone" || p === "ipad") return "iOS";
    if (p === "android") return "Android";
    if (p === "unknown" || !p) return "设备";
    return String(platform);
  }

  function svg(inner, size, stroke, fill) {
    size = size || 16;
    stroke = stroke === undefined ? 1.8 : stroke;
    fill = fill || "none";
    return '<svg width="' + size + '" height="' + size + '" viewBox="0 0 24 24" fill="' + fill +
      '" stroke="currentColor" stroke-width="' + stroke +
      '" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + inner + "</svg>";
  }

  function deviceSvg(platform, size) {
    var p = String(platform || "").toLowerCase();
    if (p === "darwin" || p === "macos" || p.indexOf("mac") >= 0) {
      return svg('<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19h20"/>', size, 1.6, "none");
    }
    if (p === "ios" || p === "iphone" || p === "ipad") {
      return svg('<rect x="7" y="2.5" width="10" height="19" rx="2.6"/><path d="M11 5h2"/>', size, 1.6, "none");
    }
    if (p === "android") {
      return svg('<rect x="7" y="3" width="10" height="18" rx="2"/><path d="M10 6h4"/><circle cx="12" cy="18" r=".6"/>', size, 1.6, "none");
    }
    if (p === "linux") {
      return svg('<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8"/><path d="M12 16v4"/>', size, 1.6, "none");
    }
    if (p === "windows" || p === "win") {
      return svg('<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 19h20"/>', size, 1.6, "none");
    }
    return svg('<rect x="4" y="3" width="16" height="18" rx="3"/><path d="M9 8h6"/><path d="M9 12h6"/>', size, 1.6, "none");
  }

  var ICON = {
    send: svg('<path d="M5 12h14"/><path d="m13 6 6 6-6 6"/>', 12, 2.2),
    upload: svg('<path d="M21 15v3a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3v-3"/><path d="M7 10l5-5 5 5"/><path d="M12 5v11"/>', 15, 1.8),
    stop: svg('<rect x="6" y="6" width="12" height="12" rx="2"/>', 12, 0, "currentColor"),
    close: svg('<path d="M6 6l12 12M18 6L6 18"/>', 15, 2),
    check: svg('<path d="m5 12 5 5L20 7"/>', 12, 2.2),
    alert: svg('<path d="M12 8v5"/><circle cx="12" cy="17" r=".6"/>', 12, 2),
    refresh: svg('<path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/>', 14, 1.8),
    gear: svg('<circle cx="12" cy="12" r="3.2"/><path d="M19.4 15a1.7 1.7 0 0 0 .34 1.87l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.7 1.7 0 0 0-1.87-.34 1.7 1.7 0 0 0-1 1.56V21a2 2 0 1 1-4 0v-.09A1.7 1.7 0 0 0 9 19.4a1.7 1.7 0 0 0-1.87.34l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06A1.7 1.7 0 0 0 4.6 15a1.7 1.7 0 0 0-1.56-1H3a2 2 0 1 1 0-4h.09A1.7 1.7 0 0 0 4.6 9a1.7 1.7 0 0 0-.34-1.87l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06A1.7 1.7 0 0 0 9 4.6a1.7 1.7 0 0 0 1-1.56V3a2 2 0 1 1 4 0v.09a1.7 1.7 0 0 0 1 1.56 1.7 1.7 0 0 0 1.87-.34l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06A1.7 1.7 0 0 0 19.4 9c.14.4.4.74.75.95H21a2 2 0 1 1 0 4h-.09a1.7 1.7 0 0 0-1.51 1.05z"/>', 14, 1.7),
    moon: svg('<path d="M21 12.8A8.5 8.5 0 1 1 11.2 3a6.5 6.5 0 0 0 9.8 9.8z"/>', 14, 1.8),
    folder: svg('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>', 14, 1.8),
    text: svg('<path d="M4 5h16"/><path d="M4 12h11"/><path d="M4 19h7"/>', 14, 1.9)
  };

  function statusInfo(status) {
    switch (status) {
      case "pending":
        return { label: "等待确认", chip: "warn", fico: "warn", active: false, cancellable: true };
      case "accepted":
        return { label: "发送中", chip: "live", fico: "live", active: true, cancellable: true };
      case "sending":
        return { label: "发送中", chip: "live", fico: "live", active: true, cancellable: true };
      case "receiving":
        return { label: "接收中", chip: "live", fico: "live", active: true, cancellable: true };
      case "done":
        return { label: "完成", chip: "ok", fico: "ok", active: false, cancellable: false };
      case "failed":
        return { label: "失败", chip: "bad", fico: "gray", active: false, cancellable: false };
      case "cancelled":
        return { label: "已停止", chip: "", fico: "gray", active: false, cancellable: false };
      case "rejected":
        return { label: "已拒绝", chip: "", fico: "gray", active: false, cancellable: false };
      case "expired":
        return { label: "已过期", chip: "", fico: "gray", active: false, cancellable: false };
      default:
        return { label: status || "—", chip: "", fico: "gray", active: false, cancellable: false };
    }
  }

  function toast(message, warn) {
    var box = $("toasts");
    if (!box) return;
    var el = document.createElement("div");
    el.className = "toast" + (warn ? " warn" : "");
    el.setAttribute("role", "status");
    var ti = document.createElement("span");
    ti.className = "ti";
    ti.innerHTML = warn ? ICON.alert : ICON.check;
    var txt = document.createElement("span");
    txt.textContent = message;
    el.appendChild(ti);
    el.appendChild(txt);
    box.appendChild(el);
    var live = $("live");
    if (live) live.textContent = message;
    setTimeout(function () {
      el.classList.add("out");
      setTimeout(function () { el.remove(); }, 240);
    }, 2600);
  }

  /* ---------------- theme ---------------- */
  function storedTheme() {
    try { return localStorage.getItem(THEME_KEY) === "light" ? "ivory" : "obsidian"; }
    catch (e) { return "obsidian"; }
  }
  function applyTheme(theme) {
    var light = theme === "ivory";
    document.body.classList.toggle("theme-ivory", light);
    document.body.classList.toggle("theme-obsidian", !light);
    try { localStorage.setItem(THEME_KEY, light ? "light" : "dark"); } catch (e) {}
    var btn = $("themeBtn");
    if (btn) btn.setAttribute("aria-label", light ? "切换深色主题" : "切换浅色主题");
  }
  applyTheme(storedTheme());

  /* ---------------- sheets ---------------- */
  function sheetOpen(id) {
    var el = $(id);
    return !!(el && el.classList.contains("on"));
  }
  function focusables(root) {
    return Array.prototype.slice.call(root.querySelectorAll(
      'button:not([disabled]):not([hidden]), [href], input:not([disabled]):not([hidden]), select, textarea, [tabindex]:not([tabindex="-1"])'
    )).filter(function (n) { return n.offsetParent !== null || n === document.activeElement; });
  }
  function openSheet(id) {
    closeSheets(true);
    var el = $(id);
    if (!el) return;
    state.lastFocus = document.activeElement;
    el.classList.add("on");
    el.removeAttribute("inert");
    el.setAttribute("aria-hidden", "false");
    $("scrim").classList.add("on");
    var focusEl = el.querySelector("[data-close-sheet]") || el.querySelector("button");
    if (focusEl) setTimeout(function () { focusEl.focus(); }, 30);
  }
  function closeSheets(keepFocus) {
    ["settingsSheet", "detailSheet"].forEach(function (id) {
      var el = $(id);
      if (!el) return;
      el.classList.remove("on");
      el.setAttribute("aria-hidden", "true");
      el.setAttribute("inert", "");
    });
    $("scrim").classList.remove("on");
    state.detailId = null;
    if (!keepFocus && state.lastFocus && document.contains(state.lastFocus)) {
      try { state.lastFocus.focus(); } catch (e) {}
    }
    state.lastFocus = null;
  }
  $("scrim").addEventListener("click", function () { closeSheets(); });
  Array.prototype.forEach.call(document.querySelectorAll("[data-close-sheet]"), function (btn) {
    btn.addEventListener("click", function () { closeSheets(); });
  });

  /* ---------------- peers ---------------- */
  function peersSignature(peers) {
    return (peers || []).map(function (p) {
      return [p.id, p.name, p.host, p.port, p.platform, p.manual ? 1 : 0].join("/");
    }).join("|");
  }

  function createPeerRow(p) {
    var row = document.createElement("div");
    row.className = "peer";
    row.tabIndex = 0;
    row.setAttribute("role", "button");
    row.innerHTML =
      '<span class="ava"></span>' +
      '<div class="who"><b><span class="pname"></span><em class="tag"></em></b><small class="pmeta"></small></div>' +
      '<button class="send-btn" type="button">发送' + ICON.send + "</button>";

    row.addEventListener("click", function (e) {
      if (e.target.closest("button")) return;
      openSend(row.dataset.peerId, [], "file");
    });
    row.addEventListener("keydown", function (e) {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        openSend(row.dataset.peerId, [], "file");
      }
    });
    row.querySelector(".send-btn").addEventListener("click", function (e) {
      e.stopPropagation();
      openSend(row.dataset.peerId, []);
    });

    row.addEventListener("dragover", function (e) {
      if (!e.dataTransfer) return;
      e.preventDefault();
      e.stopPropagation();
      e.dataTransfer.dropEffect = "copy";
      row.classList.add("dragover");
      $("dropHint").textContent = "松手将发送到 " + (row.dataset.peerName || "设备");
    });
    row.addEventListener("dragleave", function () {
      row.classList.remove("dragover");
      $("dropHint").textContent = "选择接收设备";
    });
    row.addEventListener("drop", function (e) {
      if (!e.dataTransfer || !e.dataTransfer.files.length) return;
      e.preventDefault();
      e.stopPropagation();
      row.classList.remove("dragover");
      hideDrop();
      openSend(row.dataset.peerId, Array.prototype.slice.call(e.dataTransfer.files));
    });
    return row;
  }

  function updatePeerRow(row, p) {
    row.dataset.peerId = p.id;
    row.dataset.peerName = p.name || p.host || "";
    row.setAttribute("aria-label", "发送到 " + (p.name || p.host || "设备"));
    row.title = (p.name || p.host || "") + "\n" + (p.host || "") + ":" + (p.port || "");
    row.querySelector(".ava").innerHTML = deviceSvg(p.platform, 19);
    var unresolved = p.manual && (p.platform === "unknown" || p.platform === "未知" || p.name === p.host);
    row.querySelector(".pname").textContent = unresolved ? "名称待解析" : (p.name || p.host || "未命名设备");
    row.title = unresolved
      ? (p.host || "") + ":" + (p.port || "") + "\n在手机上打开 LanFT 后会自动读取设备名"
      : (p.name || p.host || "") + "\n" + (p.host || "") + ":" + (p.port || "");
    var tag = row.querySelector(".tag");
    tag.textContent = p.manual ? (unresolved ? "待解析" : "手动") : (p.scanned ? "扫描" : "在线");
    tag.className = "tag" + (p.manual || p.scanned ? (p.scanned ? " live" : "") : " live");
    row.querySelector(".pmeta").textContent =
      (p.host || "—") + " · " + (p.port || "—") + " · " + (unresolved ? "打开手机 LanFT 以读取名称" : platformLabel(p.platform));
    row.querySelector(".send-btn").setAttribute("aria-label", "发送到 " + (p.name || p.host || "设备"));
  }

  function renderPeers(peers) {
    var list = $("peerList");
    peers = (peers || []).slice().sort(function (a, b) {
      return String(a.name || a.host || "").localeCompare(String(b.name || b.host || ""), "zh-CN");
    });
    var existing = Object.create(null);
    Array.prototype.forEach.call(list.children, function (n) { existing[n.dataset.peerId] = n; });
    var seen = Object.create(null);

    peers.forEach(function (p, idx) {
      var row = existing[p.id];
      if (!row) row = createPeerRow(p);
      updatePeerRow(row, p);
      if (list.children[idx] !== row) list.insertBefore(row, list.children[idx] || null);
      seen[p.id] = true;
    });
    Object.keys(existing).forEach(function (id) {
      if (!seen[id]) existing[id].remove();
    });

    $("peerCount").textContent = pad2(peers.length);
    document.body.classList.toggle("is-empty", peers.length === 0);
    if (state.selectedPeerId && !peers.some(function (p) { return p.id === state.selectedPeerId; })) {
      state.selectedPeerId = null;
    }
  }

  /* ---------------- transfers ---------------- */
  function rowRoute(t) {
    var peer = t.peerName || "设备";
    var route = t.direction === "in" ? peer + " → 这台电脑" : "这台电脑 → " + peer;
    if (t.status === "pending") route += " · 等待对方确认";
    else if (t.status === "cancelled") route += " · 已停止";
    else if (t.status === "failed" && t.error) route += " · " + t.error;
    else if (t.status === "rejected") route += " · 对方拒绝";
    else if (t.status === "expired") route += " · 已过期";
    else if (t.status === "done") route += t.direction === "in" ? " · 已保存" : " · 已发送";
    return route;
  }

  function createXferRow(t) {
    var row = document.createElement("div");
    row.className = "xfer";
    row.dataset.offerId = t.offerId;
    row.tabIndex = 0;
    row.setAttribute("role", "button");
    row.innerHTML =
      '<span class="fico"></span>' +
      '<div class="main">' +
        '<div class="name"><b></b><span></span></div>' +
        '<div class="route"></div>' +
        '<div class="track"><i></i></div>' +
      "</div>" +
      '<div class="right">' +
        '<div class="metric" hidden><b></b><span></span></div>' +
        '<span class="chip" hidden></span>' +
        '<button class="stop-btn" type="button" aria-label="停止传输" hidden>' + ICON.stop + "</button>" +
        '<button class="link retry" type="button" hidden>重试</button>' +
      "</div>";

    row.addEventListener("click", function (e) {
      if (e.target.closest("button")) return;
      openDetail(row.dataset.offerId);
    });
    row.addEventListener("keydown", function (e) {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        openDetail(row.dataset.offerId);
      }
    });
    row.querySelector(".stop-btn").addEventListener("click", function (e) {
      e.stopPropagation();
      cancelTransfer(row.dataset.offerId);
    });
    row.querySelector(".retry").addEventListener("click", function (e) {
      e.stopPropagation();
      retryTransfer(row.dataset.offerId);
    });
    return row;
  }

  function updateXferRow(row, t) {
    var info = statusInfo(t.status);
    var pct = pctOf(t);
    var isText = t.kind === "text";
    var fico = row.querySelector(".fico");
    fico.textContent = isText ? "TXT" : extOf(t.name);
    fico.className = "fico " + info.fico;
    var nameEl = row.querySelector(".name b");
    nameEl.textContent = isText ? (t.preview || t.name || "文字消息") : (t.name || "未命名文件");
    nameEl.title = t.name || "";
    row.querySelector(".name span").textContent = fmtBytes(t.total);
    var route = row.querySelector(".route");
    route.textContent = rowRoute(t);
    route.title = (t.error || rowRoute(t));
    var track = row.querySelector(".track i");
    track.style.width = pct + "%";

    var showTrack = ["sending", "receiving", "accepted", "cancelled"].indexOf(t.status) >= 0;
    row.classList.toggle("no-track", !showTrack);
    row.classList.toggle("done", t.status === "done");
    row.classList.toggle("cancelled", t.status === "cancelled");

    var metric = row.querySelector(".metric");
    var chip = row.querySelector(".chip");
    var stop = row.querySelector(".stop-btn");
    var retry = row.querySelector(".retry");

    metric.hidden = true;
    chip.hidden = true;
    stop.hidden = true;
    retry.hidden = true;

    if (info.active) {
      metric.hidden = false;
      metric.querySelector("b").textContent = pct + "%";
      metric.querySelector("span").textContent = fmtSpeed(t.bytesPerSec);
    }
    if (t.status === "pending") {
      chip.hidden = false;
      chip.className = "chip " + info.chip;
      chip.textContent = info.label;
    } else if (info.active) {
      chip.hidden = false;
      chip.className = "chip " + info.chip;
      chip.textContent = info.label;
    } else {
      chip.hidden = false;
      chip.className = "chip " + info.chip;
      chip.textContent = info.label;
    }
    if (info.cancellable) stop.hidden = false;
    if ((t.status === "failed" || t.status === "cancelled") && t.direction === "out") retry.hidden = false;
    row.setAttribute("aria-label", (t.name || "传输") + "，" + info.label);

    if (info.active) {
      var hist = state.speedHistory[t.offerId] || (state.speedHistory[t.offerId] = []);
      hist.push(Number(t.bytesPerSec) || 0);
      if (hist.length > 40) hist.shift();
    }
    if (!state.speedHistory[t.offerId]) state.speedHistory[t.offerId] = [];
  }

  function renderTransfers(transfers) {
    var list = $("xferList");
    transfers = (transfers || []).slice().sort(function (a, b) {
      var ta = Date.parse(a.createdAt || 0) || 0;
      var tb = Date.parse(b.createdAt || 0) || 0;
      if (tb !== ta) return tb - ta;
      return String(a.offerId).localeCompare(String(b.offerId));
    });
    var existing = Object.create(null);
    Array.prototype.forEach.call(list.children, function (n) { existing[n.dataset.offerId] = n; });
    var seen = Object.create(null);

    transfers.forEach(function (t, idx) {
      var row = existing[t.offerId];
      if (!row) row = createXferRow(t);
      updateXferRow(row, t);
      if (list.children[idx] !== row) list.insertBefore(row, list.children[idx] || null);
      seen[t.offerId] = true;
    });
    Object.keys(existing).forEach(function (id) {
      if (!seen[id]) existing[id].remove();
    });

    $("xferCount").textContent = pad2(transfers.length);
    $("xferEmpty").hidden = transfers.length > 0;

    var active = transfers.filter(function (t) {
      return t.status === "pending" || t.status === "accepted" || t.status === "sending" || t.status === "receiving";
    });
    $("stopAll").hidden = active.length === 0;

    var dot = $("statusDot");
    var text = $("statusText");
    var peers = (state.data && state.data.peers) || [];
    if (active.length) {
      dot.className = "dot busy";
      text.textContent = "传输中 · " + active.length + " 项";
    } else if (peers.length) {
      dot.className = "dot";
      text.textContent = peers.length + " 台在线";
    } else {
      dot.className = "dot off";
      text.textContent = "等待设备";
    }
    return active;
  }

  /* ---------------- inbox ---------------- */
  function fillRecv(offer, settings) {
    var dlg = $("recvDialog");
    var isText = offer.kind === "text";
    var saveDir = state.inboxSaveDir || (settings && settings.saveDir) || "";
    dlg.dataset.offerId = offer.offerId;
    dlg.dataset.kind = offer.kind || "file";
    $("recvTitle").textContent = isText ? "收到文字消息" : "收到文件请求";
    $("recvSub").textContent = "来自 " + (offer.fromName || "对方设备");
    $("recvIcon").textContent = isText ? "TXT" : extOf(offer.name);
    $("recvName").textContent = isText ? (offer.preview || "文字消息") : (offer.name || "文件");
    $("recvName").title = offer.name || "";
    $("recvMeta").textContent = fmtBytes(offer.size) + " · " + (saveDir || "保存目录");
    $("recvFrom").textContent = offer.fromName || "对方设备";
    $("recvSave").textContent = saveDir || "—";
    $("recvSave").title = saveDir || "";
    $("recvPreview").hidden = !isText || !offer.preview;
    $("recvPreview").textContent = isText ? (offer.preview || "") : "";
    $("recvAccept").textContent = isText ? "接收文字" : "接收文件";
  }

  function renderInbox(inbox, settings) {
    var dlg = $("recvDialog");
    var offer = (inbox || [])[0];
    if (!offer) {
      if (dlg.open) dlg.close();
      state.inboxOfferId = null;
      return;
    }
    if (state.inboxOfferId !== offer.offerId) {
      state.inboxSaveDir = "";
    }
    if (state.inboxOfferId !== offer.offerId || !dlg.open) {
      fillRecv(offer, settings);
      state.inboxOfferId = offer.offerId;
    }
    if (dlg.open) return;
    if (Date.now() < state.inboxCooldown) return;
    if ($("sendDialog").open || $("palette").open || sheetOpen("settingsSheet")) return;
    try { dlg.showModal(); } catch (e) {}
  }

  function inboxAction(action) {
    var dlg = $("recvDialog");
    var id = dlg.dataset.offerId;
    if (!id) return;
    var accept = action === "accept";
    var btn = accept ? $("recvAccept") : $("recvReject");
    btn.disabled = true;
    var opts = { method: "POST" };
    if (accept) {
      opts.headers = { "Content-Type": "application/json" };
      opts.body = JSON.stringify({ saveDir: state.inboxSaveDir || "" });
    }
    api("/api/inbox/" + encodeURIComponent(id) + "/" + action, opts)
      .then(function () {
        state.inboxCooldown = Date.now() + 1800;
        dlg.close();
        toast(accept ? "已接收 " + $("recvName").textContent : "已拒绝请求");
        return poll(true);
      })
      .catch(function (err) {
        state.inboxCooldown = Date.now() + 500;
        toast(err.message || "操作失败", true);
      })
      .then(function () { btn.disabled = false; });
  }

  $("recvAccept").addEventListener("click", function () { inboxAction("accept"); });
  $("recvPickDir").addEventListener("click", function () {
    var btn = $("recvPickDir");
    btn.disabled = true;
    api("/api/pick-dir", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ apply: false })
    }).then(function (res) {
      if (!res || res.cancelled || !res.path) return;
      state.inboxSaveDir = res.path;
      var offer = ((state.data && state.data.inbox) || [])[0];
      if (offer) fillRecv(offer, state.data.settings || {});
      toast("本次保存到 " + res.path);
    }).catch(function (err) {
      toast(err.message || "无法选择文件夹", true);
    }).then(function () { btn.disabled = false; });
  });
  $("recvReject").addEventListener("click", function () { inboxAction("reject"); });
  $("recvDialog").addEventListener("close", function () {
    if (Date.now() < state.inboxCooldown) return;
    state.inboxCooldown = Date.now() + 4000;
  });

  /* ---------------- detail sheet ---------------- */
  function buildSpark(offerId) {
    var hist = state.speedHistory[offerId] || [];
    var sparse = hist.length < 2;
    var pts = hist.slice(-24);
    if (sparse) pts = [0, 0];
    var max = 1;
    pts.forEach(function (v) { if (v > max) max = v; });
    var line = [];
    pts.forEach(function (v, i) {
      var x = pts.length === 1 ? 0 : (i * 260 / (pts.length - 1));
      var y = 64 - (v / max) * 50;
      line.push((i === 0 ? "M" : "L") + x.toFixed(1) + " " + y.toFixed(1));
    });
    var d = line.join(" ");
    var area = d + " L260 70 L0 70 Z";
    $("dwSparkLine").setAttribute("d", d);
    $("dwSparkArea").setAttribute("d", area);
    $("dwSparkLine").style.opacity = sparse ? ".22" : "1";
    $("dwSparkArea").style.opacity = sparse ? ".12" : ".35";
  }

  function timelineRow(label, sub, cls) {
    var row = document.createElement("div");
    row.className = "tl" + (cls ? " " + cls : "");
    var dot = document.createElement("i");
    var body = document.createElement("div");
    var b = document.createElement("b");
    b.textContent = label;
    var span = document.createElement("span");
    span.textContent = sub || "—";
    body.appendChild(b);
    body.appendChild(span);
    row.appendChild(dot);
    row.appendChild(body);
    return row;
  }

  function renderDetail() {
    if (!state.detailId || !state.data) return;
    var t = (state.data.transfers || []).filter(function (x) { return x.offerId === state.detailId; })[0];
    if (!t) { closeSheets(); return; }
    var info = statusInfo(t.status);
    var pct = pctOf(t);
    var peer = t.peerName || "设备";
    var isText = t.kind === "text";
    $("dwSub").textContent = t.direction === "in" ? "来自 " + peer : "发送到 " + peer;
    $("dwIcon").textContent = isText ? "TXT" : extOf(t.name);
    $("dwIcon").className = "fico " + info.fico;
    $("dwName").textContent = isText ? (t.preview || t.name || "文字消息") : (t.name || "未命名文件");
    $("dwName").title = t.name || "";
    var where = t.direction === "in" ? (t.localPath || (state.data.settings && state.data.settings.saveDir) || "保存目录") : "本机文件";
    $("dwMeta").textContent = fmtBytes(t.total) + " · " + where;
    $("dwMeta").title = where;
    $("dwPct").textContent = pct + "%";
    $("dwSpeed").textContent = info.active ? fmtSpeed(t.bytesPerSec) : "—";
    $("dwEta").textContent = fmtEta(t);
    $("dwType").textContent = isText ? "文字消息" : (extOf(t.name) === "FILE" ? "文件" : extOf(t.name) + " 文件");
    var textWrap = $("dwTextWrap");
    if (isText && (t.text || t.preview)) {
      textWrap.hidden = false;
      $("dwText").textContent = t.text || t.preview;
    } else {
      textWrap.hidden = true;
      $("dwText").textContent = "";
    }
    $("dwFromLabel").textContent = t.direction === "in" ? "来源" : "目标";
    var from = peer;
    if (t.peerHost) from += " · " + t.peerHost + (t.peerPort ? ":" + t.peerPort : "");
    $("dwFrom").textContent = from;
    $("dwFrom").title = from;
    $("dwStarted").textContent = fmtTime(t.createdAt);
    $("dwId").textContent = String(t.offerId || "").slice(0, 8) || "—";
    $("dwId").title = t.offerId || "";

    var tl = $("dwTimeline");
    tl.innerHTML = "";
    tl.appendChild(timelineRow("请求已创建", fmtTime(t.createdAt), "done"));
    if (t.status === "pending") {
      tl.appendChild(timelineRow("等待对方确认", "—", "live"));
      tl.appendChild(timelineRow("写入完成", "等待中", ""));
    } else if (info.active) {
      tl.appendChild(timelineRow((t.status === "receiving" ? "正在接收" : "正在发送") + " · " + pct + "%",
        fmtSpeed(t.bytesPerSec), "live"));
      tl.appendChild(timelineRow("写入完成", "等待中", ""));
    } else if (t.status === "done") {
      tl.appendChild(timelineRow("传输完成", "100%", "done"));
      tl.appendChild(timelineRow("写入完成", "已完成", "done"));
    } else if (t.status === "failed") {
      tl.appendChild(timelineRow("传输失败", t.error || "连接中断", "bad"));
      tl.appendChild(timelineRow("写入完成", "未完成", ""));
    } else if (t.status === "cancelled") {
      tl.appendChild(timelineRow("已停止", "—", ""));
      tl.appendChild(timelineRow("写入完成", "未完成", ""));
    } else if (t.status === "rejected") {
      tl.appendChild(timelineRow("对方已拒绝", "—", ""));
      tl.appendChild(timelineRow("写入完成", "未开始", ""));
    } else if (t.status === "expired") {
      tl.appendChild(timelineRow("请求已过期", "—", ""));
      tl.appendChild(timelineRow("写入完成", "未开始", ""));
    }
    buildSpark(t.offerId);

    var showStop = info.cancellable;
    var showRetry = (t.status === "failed" || t.status === "cancelled") && t.direction === "out";
    $("dwStop").hidden = !showStop;
    $("dwRetry").hidden = !showRetry;
    $("dwActions").hidden = !(showStop || showRetry);
  }

  function openDetail(id) {
    if (!state.data) return;
    var t = (state.data.transfers || []).filter(function (x) { return x.offerId === id; })[0];
    if (!t) return;
    openSheet("detailSheet");
    state.detailId = id;
    renderDetail();
  }

  $("dwCopy").addEventListener("click", function () {
    var text = $("dwText").textContent;
    if (!text) return;
    var done = function () { toast("文字已复制"); };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done).catch(function () { toast("复制失败", true); });
    } else {
      var area = document.createElement("textarea");
      area.value = text;
      document.body.appendChild(area);
      area.select();
      try { document.execCommand("copy"); done(); } catch (e) { toast("复制失败", true); }
      area.remove();
    }
  });

  $("dwStop").addEventListener("click", function () {
    if (state.detailId) cancelTransfer(state.detailId);
  });
  $("dwRetry").addEventListener("click", function () {
    if (state.detailId) retryTransfer(state.detailId);
  });

  /* ---------------- transfer actions ---------------- */
  function findTransfer(id) {
    return ((state.data && state.data.transfers) || []).filter(function (t) { return t.offerId === id; })[0];
  }

  function cancelTransfer(id) {
    var t = findTransfer(id);
    api("/api/transfers/" + encodeURIComponent(id) + "/cancel", { method: "POST" })
      .then(function () {
        toast("已停止：" + ((t && t.name) || "传输"), true);
        return poll(true);
      })
      .catch(function (err) { toast(err.message || "停止失败", true); });
  }

  function retryTransfer(id) {
    api("/api/transfers/" + encodeURIComponent(id) + "/retry", { method: "POST" })
      .then(function () {
        toast("已重新发起传输");
        return poll(true);
      })
      .catch(function (err) { toast(err.message || "重试失败", true); });
  }

  $("stopAll").addEventListener("click", function () {
    var active = ((state.data && state.data.transfers) || []).filter(function (t) {
      return t.status === "pending" || t.status === "accepted" || t.status === "sending" || t.status === "receiving";
    });
    if (!active.length) return;
    Promise.all(active.map(function (t) {
      return api("/api/transfers/" + encodeURIComponent(t.offerId) + "/cancel", { method: "POST" })
        .catch(function () { return null; });
    })).then(function () {
      toast("已停止 " + active.length + " 项传输", true);
      return poll(true);
    });
  });

  /* ---------------- settings ---------------- */
  function fillSettings() {
    if (!state.data) return;
    var s = state.data.settings || {};
    var me = state.data.me || {};
    $("setName").value = s.name || me.name || "";
    $("setDir").value = s.saveDir || "";
    $("setDir").title = s.saveDir || "";
    $("kvAddr").textContent = me.ip || "—";
    $("kvTcp").textContent = me.port || "—";
    $("kvUdp").textContent = me.discoveryPort || "—";
    $("kvPlatform").textContent = platformLabel(me.platform);
  }

  $("settingsBtn").addEventListener("click", function () {
    fillSettings();
    openSheet("settingsSheet");
  });

  $("saveSettings").addEventListener("click", function () {
    var name = $("setName").value.trim();
    if (!name) { toast("名称不能为空", true); $("setName").focus(); return; }
    var saveDir = $("setDir").value.trim();
    var btn = $("saveSettings");
    btn.disabled = true;
    api("/api/settings", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name: name, saveDir: saveDir })
    }).then(function () {
      closeSheets();
      toast("设置已保存");
      return poll(true);
    }).catch(function (err) {
      toast(err.message || "保存失败", true);
    }).then(function () { btn.disabled = false; });
  });

  $("btnPickDir").addEventListener("click", function () {
    var btn = $("btnPickDir");
    btn.disabled = true;
    api("/api/pick-dir", { method: "POST" }).then(function (res) {
      if (!res || res.cancelled) return;
      if (res.path) {
        $("setDir").value = res.path;
        $("setDir").title = res.path;
        toast("保存目录已更新");
      }
      return poll(true);
    }).catch(function (err) {
      toast(err.message || "无法选择文件夹", true);
    }).then(function () { btn.disabled = false; });
  });

  /* ---------------- send dialog ---------------- */
  var sendDialog = $("sendDialog");

  function currentPeer() {
    var peers = (state.data && state.data.peers) || [];
    return peers.filter(function (p) { return p.id === state.selectedPeerId; })[0] || null;
  }

  function renderTargets() {
    var box = $("sendTargets");
    var peers = (state.data && state.data.peers) || [];
    box.innerHTML = "";
    var locked = null;
    if (state.lockedPeerId) {
      locked = peers.filter(function (p) { return p.id === state.lockedPeerId; })[0] || null;
      if (!locked) state.lockedPeerId = null;
    }
    if (locked) {
      state.selectedPeerId = locked.id;
      var fixed = document.createElement("div");
      fixed.className = "target-locked";
      fixed.title = (locked.name || locked.host || "") + " · " + (locked.host || "") + ":" + (locked.port || "");
      var fixedMini = document.createElement("span");
      fixedMini.className = "mini";
      fixedMini.innerHTML = deviceSvg(locked.platform, 12);
      var fixedName = document.createElement("span");
      fixedName.className = "lbl";
      fixedName.textContent = locked.name || locked.host || "设备";
      var fixedHost = document.createElement("span");
      fixedHost.className = "host";
      fixedHost.textContent = (locked.host || "") + (locked.port ? ":" + locked.port : "");
      fixed.appendChild(fixedMini);
      fixed.appendChild(fixedName);
      fixed.appendChild(fixedHost);
      box.appendChild(fixed);
      updateSendButton();
      return;
    }
    if (!peers.length) {
      var empty = document.createElement("div");
      empty.className = "targets-empty";
      empty.textContent = "暂无可用设备";
      box.appendChild(empty);
      updateSendButton();
      return;
    }
    if (!currentPeer()) state.selectedPeerId = peers.length === 1 ? peers[0].id : null;
    peers.forEach(function (p) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "target" + (p.id === state.selectedPeerId ? " on" : "");
      btn.dataset.peerId = p.id;
      var mini = document.createElement("span");
      mini.className = "mini";
      mini.innerHTML = deviceSvg(p.platform, 12);
      var lbl = document.createElement("span");
      lbl.className = "lbl";
      lbl.textContent = p.name || p.host || "设备";
      btn.appendChild(mini);
      btn.appendChild(lbl);
      btn.title = (p.name || p.host || "") + " · " + (p.host || "") + ":" + (p.port || "");
      btn.addEventListener("click", function () {
        state.selectedPeerId = p.id;
        renderTargets();
      });
      box.appendChild(btn);
    });
    updateSendButton();
  }

  function updateSendButton() {
    var btn = $("sendGo");
    if (!btn) return;
    var hasContent = state.sendMode === "text"
      ? $("sendText").value.trim().length > 0
      : state.files.length > 0;
    btn.disabled = state.sending || !hasContent || !state.selectedPeerId;
    btn.textContent = state.sending ? "发送中…" : "发送";
  }

  function setSendMode(mode) {
    state.sendMode = mode === "text" ? "text" : "file";
    Array.prototype.forEach.call(document.querySelectorAll("#sendMode button"), function (b) {
      var on = b.dataset.mode === state.sendMode;
      b.classList.toggle("on", on);
      b.setAttribute("aria-selected", on ? "true" : "false");
    });
    $("filePane").hidden = state.sendMode !== "file";
    $("textPane").hidden = state.sendMode !== "text";
    $("sendSub").textContent = state.sendMode === "text"
      ? "文字会以 UTF-8 文本发送，对方确认后接收"
      : (state.lockedPeerId ? "文件会请求对方确认后开始传输" : "选择设备与文件，对方确认后开始传输");
    updateSendButton();
  }

  function renderFiles() {
    var ul = $("fileList");
    ul.innerHTML = "";
    state.files.forEach(function (f, idx) {
      var li = document.createElement("li");
      var nm = document.createElement("span");
      nm.className = "nm";
      nm.textContent = f.name;
      nm.title = f.name;
      var sz = document.createElement("span");
      sz.className = "sz";
      sz.textContent = fmtBytes(f.size);
      var x = document.createElement("button");
      x.type = "button";
      x.className = "x";
      x.setAttribute("aria-label", "移除 " + f.name);
      x.innerHTML = ICON.close;
      x.addEventListener("click", function () {
        state.files.splice(idx, 1);
        renderFiles();
      });
      li.appendChild(nm);
      li.appendChild(sz);
      li.appendChild(x);
      ul.appendChild(li);
    });
    $("sendDropText").textContent = state.files.length ? "继续添加文件…" : "点击选择文件，或拖到这里";
    updateSendButton();
  }

  function openSend(peerId, files, mode) {
    var peers = (state.data && state.data.peers) || [];
    var target = peerId ? peers.filter(function (p) { return p.id === peerId; })[0] || null : null;
    state.lockedPeerId = target ? target.id : null;
    if (target) {
      state.selectedPeerId = target.id;
    } else if (!currentPeer()) {
      state.selectedPeerId = peers.length === 1 ? peers[0].id : null;
    }
    state.files = files ? Array.prototype.slice.call(files) : [];
    $("sendText").value = "";
    updateTextCount();
    renderTargets();
    renderFiles();
    setSendMode(mode || "file");
    if (!sendDialog.open) sendDialog.showModal();
    if (state.sendMode === "text") setTimeout(function () { $("sendText").focus(); }, 40);
  }

  $("fileInput").addEventListener("change", function () {
    state.files = state.files.concat(Array.prototype.slice.call($("fileInput").files || []));
    $("fileInput").value = "";
    renderFiles();
  });

  $("sendDrop").addEventListener("dragover", function (e) {
    if (!e.dataTransfer) return;
    e.preventDefault();
    e.stopPropagation();
    e.dataTransfer.dropEffect = "copy";
  });
  $("sendDrop").addEventListener("drop", function (e) {
    if (!e.dataTransfer || !e.dataTransfer.files.length) return;
    e.preventDefault();
    e.stopPropagation();
    state.files = state.files.concat(Array.prototype.slice.call(e.dataTransfer.files));
    renderFiles();
  });

  $("sendCancel").addEventListener("click", function () {
    if (state.sending) return;
    sendDialog.close();
  });
  sendDialog.addEventListener("cancel", function (e) {
    if (state.sending) e.preventDefault();
  });
  sendDialog.addEventListener("close", function () {
    if (state.sending) return;
    state.files = [];
    renderFiles();
  });

  $("sendGo").addEventListener("click", function () {
    if (state.sending) return;
    if (state.sendMode === "text") {
      sendTextMessage();
      return;
    }
    var peerId = state.selectedPeerId;
    if (!peerId || !state.files.length) return;
    state.sending = true;
    updateSendButton();
    var remaining = [];
    var sent = 0;
    var firstErr = "";

    var chain = Promise.resolve();
    state.files.slice().forEach(function (f) {
      chain = chain.then(function () {
        var fd = new FormData();
        fd.append("peer", peerId);
        fd.append("file", f, f.name);
        return api("/api/send", { method: "POST", body: fd }).then(function () {
          sent++;
        }).catch(function (err) {
          remaining.push(f);
          if (!firstErr) firstErr = (f.name || "文件") + "：" + (err.message || "发送失败");
        });
      });
    });

    chain.then(function () {
      state.sending = false;
      state.files = remaining;
      renderFiles();
      if (!remaining.length) {
        sendDialog.close();
        toast(sent > 1 ? "已发送 " + sent + " 个文件" : "已发送文件请求");
      } else {
        toast(firstErr + (sent ? "（已发送 " + sent + " 个）" : ""), true);
      }
      return poll(true);
    }).catch(function (err) {
      state.sending = false;
      toast(err.message || "发送失败", true);
      updateSendButton();
    });
  });

  /* ---------------- text input ---------------- */
  function updateTextCount() {
    var value = $("sendText").value;
    $("sendTextCount").textContent = Array.from(value).length + " 字";
  }

  function sendTextMessage() {
    if (state.sending) return;
    var text = $("sendText").value;
    if (!text.trim() || !state.selectedPeerId) return;
    state.sending = true;
    updateSendButton();
    api("/api/send-text", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ peer: state.selectedPeerId, text: text })
    }).then(function () {
      state.sending = false;
      $("sendText").value = "";
      updateTextCount();
      sendDialog.close();
      toast("已发送文字消息");
      return poll(true);
    }).catch(function (err) {
      state.sending = false;
      toast(err.message || "发送失败", true);
      updateSendButton();
    });
  }

  Array.prototype.forEach.call(document.querySelectorAll("#sendMode button"), function (btn) {
    btn.addEventListener("click", function () { setSendMode(btn.dataset.mode); });
  });
  $("sendText").addEventListener("input", function () {
    updateTextCount();
    updateSendButton();
  });
  $("sendText").addEventListener("keydown", function (e) {
    if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
      e.preventDefault();
      $("sendGo").click();
    }
  });

  /* ---------------- manual peer ---------------- */
  $("manualForm").addEventListener("submit", function (e) {
    e.preventDefault();
    var host = $("manualHost").value.trim();
    var port = parseInt($("manualPort").value, 10) || 53317;
    if (!host) { $("manualHost").focus(); return; }
    var btn = $("manualAdd");
    btn.disabled = true;
    api("/api/peers/manual", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ host: host, port: port })
    }).then(function () {
      $("manualHost").value = "";
      toast("已添加 " + host);
      return poll(true);
    }).catch(function (err) {
      toast(err.message || "添加失败", true);
    }).then(function () { btn.disabled = false; });
  });

  $("refreshBtn").addEventListener("click", function () {
    var btn = $("refreshBtn");
    btn.disabled = true;
    btn.textContent = "扫描中…";
    api("/api/discover/scan", { method: "POST" })
      .then(function (res) {
        var found = (res && res.found) || [];
        return poll(true).then(function () {
          if (!found.length) {
            toast("扫描完成：未发现正在运行 LanFT 的设备", true);
          } else if (found.length === 1) {
            toast("已发现 " + (found[0].name || found[0].host));
          } else {
            toast("已发现 " + found.length + " 台设备");
          }
        });
      })
      .catch(function (err) {
        return poll(true).then(function () {
          toast(err.message || "扫描失败", true);
        });
      })
      .then(function () {
        btn.disabled = false;
        btn.textContent = "刷新";
      });
  });

  /* ---------------- drag & drop ---------------- */
  var dropEl = $("drop");
  var dragDepth = 0;

  function hideDrop() {
    dragDepth = 0;
    dropEl.classList.remove("on");
    $("dropHint").textContent = "选择接收设备";
  }

  function hasFiles(e) {
    if (!e.dataTransfer || !e.dataTransfer.types) return false;
    return Array.prototype.indexOf.call(e.dataTransfer.types, "Files") >= 0;
  }

  document.addEventListener("dragenter", function (e) {
    if (!hasFiles(e) || sendDialog.open) return;
    dragDepth++;
    dropEl.classList.add("on");
  });
  document.addEventListener("dragover", function (e) {
    if (!hasFiles(e)) return;
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = "copy";
  });
  document.addEventListener("dragleave", function () {
    if (dragDepth > 0) dragDepth--;
    if (dragDepth <= 0) hideDrop();
  });
  document.addEventListener("dragend", hideDrop);
  document.addEventListener("drop", function (e) {
    if (!e.dataTransfer || !e.dataTransfer.files.length) return;
    e.preventDefault();
    hideDrop();
    if (sendDialog.open) return;
    openSend(null, Array.prototype.slice.call(e.dataTransfer.files), "file");
  });

  /* ---------------- paste ---------------- */
  document.addEventListener("paste", function (e) {
    if (!e.clipboardData || !e.clipboardData.files || !e.clipboardData.files.length) return;
    var tag = (document.activeElement && document.activeElement.tagName) || "";
    if (tag === "INPUT" || tag === "TEXTAREA") return;
    var files = Array.prototype.slice.call(e.clipboardData.files);
    if (sendDialog.open) {
      state.files = state.files.concat(files);
      renderFiles();
    } else {
      openSend(null, files, "file");
    }
    toast("已从剪贴板添加 " + files.length + " 个文件");
  });

  /* ---------------- command palette ---------------- */
  var palette = $("palette");
  var palInput = $("palInput");
  var palList = $("palList");
  var palActions = [];
  var palFiltered = [];
  var palSel = 0;

  function buildPaletteActions() {
    var actions = [];
    var peers = (state.data && state.data.peers) || [];
    peers.forEach(function (p) {
      actions.push({
        label: "发送到 " + (p.name || p.host),
        icon: deviceSvg(p.platform, 14),
        run: function () { openSend(p.id, [], "file"); }
      });
    });
    actions.push({ label: "发送文件", icon: ICON.upload, run: function () { openSend(null, [], "file"); } });
    actions.push({ label: "发送文字", icon: ICON.text, run: function () { openSend(null, [], "text"); } });
    var hasActive = ((state.data && state.data.transfers) || []).some(function (t) {
      return t.status === "pending" || t.status === "accepted" || t.status === "sending" || t.status === "receiving";
    });
    if (hasActive) {
      actions.push({ label: "全部停止", icon: ICON.stop, run: function () { $("stopAll").click(); } });
    }
    actions.push({ label: "打开设置", icon: ICON.gear, run: function () { fillSettings(); openSheet("settingsSheet"); } });
    actions.push({ label: "切换深色 / 浅色", icon: ICON.moon, run: function () {
      applyTheme(document.body.classList.contains("theme-ivory") ? "obsidian" : "ivory");
    } });
    actions.push({ label: "刷新附近设备", icon: ICON.refresh, run: function () { $("refreshBtn").click(); } });
    return actions;
  }

  function renderPalette() {
    palList.innerHTML = "";
    if (!palFiltered.length) {
      var empty = document.createElement("li");
      empty.className = "pal-empty";
      empty.textContent = "没有匹配项";
      palList.appendChild(empty);
      return;
    }
    palFiltered.forEach(function (item, idx) {
      var li = document.createElement("li");
      li.className = "pal-item" + (idx === palSel ? " sel" : "");
      var pi = document.createElement("span");
      pi.className = "pi";
      pi.innerHTML = item.icon;
      var lbl = document.createElement("span");
      lbl.className = "lbl";
      lbl.textContent = item.label;
      var k = document.createElement("span");
      k.className = "k";
      k.innerHTML = "<kbd>Enter</kbd>";
      li.appendChild(pi);
      li.appendChild(lbl);
      li.appendChild(k);
      li.addEventListener("mousemove", function () {
        if (palSel !== idx) { palSel = idx; renderPalette(); }
      });
      li.addEventListener("click", function () { runPalette(idx); });
      palList.appendChild(li);
    });
  }

  function runPalette(idx) {
    var item = palFiltered[idx];
    if (!item) return;
    palette.close();
    setTimeout(item.run, 40);
  }

  function openPalette() {
    palActions = buildPaletteActions();
    palFiltered = palActions.slice();
    palSel = 0;
    palInput.value = "";
    renderPalette();
    if (!palette.open) palette.showModal();
    setTimeout(function () { palInput.focus(); }, 30);
  }

  palInput.addEventListener("input", function () {
    var q = palInput.value.trim().toLowerCase();
    palFiltered = palActions.filter(function (a) { return a.label.toLowerCase().indexOf(q) >= 0; });
    palSel = 0;
    renderPalette();
  });
  palInput.addEventListener("keydown", function (e) {
    if (e.key === "ArrowDown") {
      e.preventDefault();
      palSel = Math.min(palSel + 1, Math.max(0, palFiltered.length - 1));
      renderPalette();
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      palSel = Math.max(palSel - 1, 0);
      renderPalette();
    } else if (e.key === "Enter") {
      e.preventDefault();
      runPalette(palSel);
    }
  });
  $("paletteBtn").addEventListener("click", openPalette);

  /* ---------------- keyboard ---------------- */
  document.addEventListener("keydown", function (e) {
    if ((e.metaKey || e.ctrlKey) && String(e.key).toLowerCase() === "k") {
      e.preventDefault();
      if (palette.open) palette.close();
      else openPalette();
      return;
    }
    if (e.key === "Escape") {
      if (dropEl.classList.contains("on")) hideDrop();
      if (sheetOpen("settingsSheet") || sheetOpen("detailSheet")) closeSheets();
    }
    if (e.key === "Tab") {
      var sheet = sheetOpen("detailSheet") ? $("detailSheet") : (sheetOpen("settingsSheet") ? $("settingsSheet") : null);
      if (!sheet) return;
      var items = focusables(sheet);
      if (!items.length) return;
      var first = items[0];
      var last = items[items.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }
  });

  $("themeBtn").addEventListener("click", function () {
    applyTheme(document.body.classList.contains("theme-ivory") ? "obsidian" : "ivory");
  });

  /* ---------------- state / poll ---------------- */
  function render(data) {
    state.data = data;
    var me = data.me || {};
    var settings = data.settings || {};
    var peers = data.peers || [];
    var transfers = data.transfers || [];

    $("deviceAva").textContent = (Array.from(String(me.name || "L").trim())[0] || "L").toUpperCase();
    $("deviceName").textContent = me.name || "LanFT";
    $("deviceName").title = me.name || "";
    $("devicePlatform").textContent = "· " + platformLabel(me.platform);
    $("localAddr").textContent = me.ip || "—";
    $("tcpPort").textContent = me.port || "—";
    $("udpPort").textContent = me.discoveryPort || "—";
    $("kvAddr").textContent = me.ip || "—";
    $("kvTcp").textContent = me.port || "—";
    $("kvUdp").textContent = me.discoveryPort || "—";
    $("kvPlatform").textContent = platformLabel(me.platform);

    renderPeers(peers);
    renderTransfers(transfers);
    renderInbox(data.inbox || [], settings);

    var sig = peersSignature(peers);
    if (sig !== state.sendPeersSig) {
      state.sendPeersSig = sig;
      if (sendDialog.open) renderTargets();
    }

    if (state.detailId) renderDetail();
  }

  var pollTimer = null;
  var polling = false;

  function fetchState() {
    return api("/api/state").then(function (data) {
      state.offline = false;
      render(data);
      return data;
    }).catch(function (err) {
      if (!state.offline) {
        state.offline = true;
        toast("无法连接本机服务", true);
      }
      $("statusText").textContent = "无法连接本机服务";
      $("statusDot").className = "dot off";
      throw err;
    });
  }

  function poll(force) {
    if (polling) return Promise.resolve(state.data);
    if (document.hidden && !force) return Promise.resolve(state.data);
    polling = true;
    return fetchState().catch(function () { return state.data; }).then(function (data) {
      polling = false;
      clearTimeout(pollTimer);
      if (!document.hidden) pollTimer = setTimeout(function () { poll(false); }, POLL_MS);
      return data;
    });
  }

  document.addEventListener("visibilitychange", function () {
    if (!document.hidden) poll(true);
    else clearTimeout(pollTimer);
  });

  window.addEventListener("scroll", function () {
    $("topbar").classList.toggle("scrolled", window.scrollY > 4);
  }, { passive: true });

  poll(true);
})();