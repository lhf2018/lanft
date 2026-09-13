const state = {
  selectedPeerId: null,
  inboxShown: null,
};

async function api(path, opts = {}) {
  const res = await fetch(path, opts);
  if (!res.ok) {
    const t = await res.text();
    throw new Error(t || res.statusText);
  }
  const ct = res.headers.get("content-type") || "";
  if (ct.includes("application/json")) return res.json();
  return res.text();
}

function fmtBytes(n) {
  if (!n && n !== 0) return "—";
  const u = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  let x = Number(n);
  while (x >= 1024 && i < u.length - 1) {
    x /= 1024;
    i++;
  }
  return `${x.toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

function fmtSpeed(bps) {
  if (!bps) return "";
  return `${fmtBytes(bps)}/s`;
}

function statusLabel(s) {
  const map = {
    pending: "等待确认",
    accepted: "已接受",
    rejected: "已拒绝",
    expired: "已过期",
    sending: "发送中",
    receiving: "接收中",
    done: "完成",
    failed: "失败",
  };
  return map[s] || s;
}

function render(data) {
  document.getElementById("meName").textContent = data.me?.name || "";
  document.getElementById("setName").value = data.settings?.name || "";
  document.getElementById("setDir").value = data.settings?.saveDir || "";
  document.getElementById("hint").textContent = data.hint || "";

  const transfers = data.transfers || [];
  const busy = transfers.some((t) => ["sending", "receiving", "pending"].includes(t.status));
  const dot = document.getElementById("statusDot");
  const st = document.getElementById("statusText");
  if (busy) {
    dot.className = "dot busy";
    st.textContent = "传输中";
  } else {
    dot.className = "dot idle";
    st.textContent = (data.peers || []).length ? "空闲" : "发现中";
  }

  const list = document.getElementById("peerList");
  const empty = document.getElementById("emptyPeers");
  list.innerHTML = "";
  const peers = data.peers || [];
  empty.style.display = peers.length ? "none" : "block";
  peers.forEach((p) => {
    const li = document.createElement("li");
    li.innerHTML = `
      <div class="peer-meta">
        <strong>${escapeHtml(p.name || p.host)}</strong>
        <span>${escapeHtml(p.host)}:${p.port} · ${escapeHtml(p.platform || "device")}${p.manual ? " · 手动" : ""}</span>
      </div>
      <button type="button" data-peer="${escapeHtml(p.id)}">发送文件</button>
    `;
    li.querySelector("button").addEventListener("click", () => openSend(p));
    list.appendChild(li);
  });

  const box = document.getElementById("transfers");
  if (!transfers.length) {
    box.innerHTML = '<p class="muted">暂无传输</p>';
  } else {
    box.innerHTML = transfers
      .slice()
      .reverse()
      .map((t) => {
        const pct = t.total ? Math.min(100, Math.round((t.done / t.total) * 100)) : 0;
        const dir = t.direction === "in" ? "↓ 接收" : "↑ 发送";
        const err = t.error ? `<div class="err">${escapeHtml(t.error)}</div>` : "";
        const ok = t.status === "done" ? '<div class="ok">已完成</div>' : "";
        return `
          <div class="xfer">
            <div class="xfer-top">
              <strong>${escapeHtml(t.name)}</strong>
              <span>${dir} · ${statusLabel(t.status)}</span>
            </div>
            <div class="xfer-top muted">
              <span>${fmtBytes(t.done)} / ${fmtBytes(t.total)}</span>
              <span>${fmtSpeed(t.bytesPerSec)} · ${pct}%</span>
            </div>
            <div class="bar"><i style="width:${pct}%"></i></div>
            ${err}${ok}
          </div>`;
      })
      .join("");
  }

  const inbox = (data.inbox || [])[0];
  const dlg = document.getElementById("inboxDialog");
  if (inbox) {
    if (state.inboxShown !== inbox.offerId) {
      state.inboxShown = inbox.offerId;
      document.getElementById("inboxMeta").textContent =
        `${inbox.fromName || "未知设备"} 想发送「${inbox.name}」（${fmtBytes(inbox.size)}）`;
      dlg.dataset.offerId = inbox.offerId;
      if (!dlg.open) dlg.showModal();
    }
  } else if (dlg.open) {
    dlg.close();
    state.inboxShown = null;
  }
}

function escapeHtml(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function openSend(peer) {
  state.selectedPeerId = peer.id;
  document.getElementById("selectedPeerId").value = peer.id;
  document.getElementById("sendPeerName").textContent = peer.name || peer.host;
  document.getElementById("sendFile").value = "";
  document.getElementById("sendErr").textContent = "";
  document.getElementById("sendDialog").showModal();
}

async function tick() {
  try {
    const data = await api("/api/state");
    render(data);
  } catch (e) {
    document.getElementById("statusText").textContent = "无法连接本机服务";
  }
}

document.getElementById("btnRefresh").addEventListener("click", tick);

document.getElementById("manualForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const host = document.getElementById("manualHost").value.trim();
  const port = Number(document.getElementById("manualPort").value || 53317);
  try {
    await api("/api/peers/manual", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ host, port }),
    });
    await tick();
  } catch (err) {
    alert("添加失败：" + err.message);
  }
});

document.getElementById("settingsForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  try {
    await api("/api/settings", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        name: document.getElementById("setName").value,
        saveDir: document.getElementById("setDir").value,
      }),
    });
    await tick();
  } catch (err) {
    alert("保存失败：" + err.message);
  }
});

document.getElementById("btnPickDir").addEventListener("click", async () => {
  const btn = document.getElementById("btnPickDir");
  btn.disabled = true;
  btn.textContent = "选择中…";
  try {
    const res = await api("/api/pick-dir", { method: "POST" });
    if (res.cancelled) return;
    if (res.path) {
      document.getElementById("setDir").value = res.path;
    }
    await tick();
  } catch (err) {
    alert("选择文件夹失败：" + err.message);
  } finally {
    btn.disabled = false;
    btn.textContent = "选择文件夹";
  }
});

document.getElementById("setDir").addEventListener("click", () => {
  document.getElementById("btnPickDir").click();
});

document.getElementById("btnPickDir").addEventListener("click", async () => {
  const btn = document.getElementById("btnPickDir");
  btn.disabled = true;
  btn.textContent = "选择中…";
  try {
    const res = await api("/api/pick-dir", { method: "POST" });
    if (res.cancelled) return;
    if (res.path) {
      document.getElementById("setDir").value = res.path;
    }
    await tick();
  } catch (err) {
    alert("选择文件夹失败：" + err.message);
  } finally {
    btn.disabled = false;
    btn.textContent = "选择文件夹";
  }
});

document.getElementById("setDir").addEventListener("click", () => {
  document.getElementById("btnPickDir").click();
});

document.getElementById("sendCancel").addEventListener("click", () => {
  document.getElementById("sendDialog").close();
});

document.getElementById("sendForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const fileInput = document.getElementById("sendFile");
  const errEl = document.getElementById("sendErr");
  errEl.textContent = "";
  const file = fileInput.files?.[0];
  const peerId = state.selectedPeerId;
  if (!file || !peerId) {
    errEl.textContent = "请选择文件";
    return;
  }
  const fd = new FormData();
  fd.append("peerId", peerId);
  fd.append("file", file);
  const btn = document.getElementById("sendGo");
  btn.disabled = true;
  try {
    await api("/api/send", { method: "POST", body: fd });
    document.getElementById("sendDialog").close();
  } catch (err) {
    errEl.textContent = err.message || "发送失败";
  } finally {
    btn.disabled = false;
  }
});

document.getElementById("inboxAccept").addEventListener("click", async () => {
  const id = document.getElementById("inboxDialog").dataset.offerId;
  try {
    await api(`/api/inbox/${id}/accept`, { method: "POST" });
    document.getElementById("inboxDialog").close();
    state.inboxShown = null;
  } catch (err) {
    alert(err.message);
  }
});

document.getElementById("inboxReject").addEventListener("click", async () => {
  const id = document.getElementById("inboxDialog").dataset.offerId;
  try {
    await api(`/api/inbox/${id}/reject`, { method: "POST" });
    document.getElementById("inboxDialog").close();
    state.inboxShown = null;
  } catch (err) {
    alert(err.message);
  }
});

tick();
setInterval(tick, 500);
