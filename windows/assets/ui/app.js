(() => {
  const TOK = new URLSearchParams(location.search).get("token") || "";
  const TABS = [
    { id: "burn", label: "刻录光盘", lead: "ImgBurn 联动内核（推荐实测）与 Windows 内置 IMAPI2" },
    { id: "iso", label: "制作镜像", lead: "调用 IMAPI2FS 封装 UDF / ISO9660 并自动生成校验清单" },
    { id: "check", label: "盘片体检", lead: "IOCTL_SCSI_PASS_THROUGH_DIRECT 光驱直探与 USB 节电核查" },
    { id: "more", label: "更多功能", lead: "刻后 SHA256SUMS.txt 核验与 ImgBurn 纯净版配置" },
    { id: "log", label: "底层日志", lead: "实时执行记录与 SCSI / ImgBurn 命令输出" },
  ];
  let cur = "burn";
  const $ = (id) => document.getElementById(id);
  const api = async (p, body) => {
    const res = await fetch(p, {
      method: body ? "POST" : "GET",
      headers: { "Content-Type": "application/json", "X-SL-Token": TOK },
      body: body ? JSON.stringify(body) : undefined,
    });
    return res.json();
  };
  const esc = (s) => (s || "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  function renderNav() {
    $("nav").innerHTML = TABS.map((t) => `<button class="nav-btn ${t.id === cur ? "active" : ""}" data-id="${t.id}">${t.label}</button>`).join("");
    $("nav").querySelectorAll(".nav-btn").forEach((b) => b.onclick = () => switchTab(b.dataset.id));
  }
  function switchTab(id) {
    cur = id;
    const t = TABS.find((x) => x.id === id);
    $("page-title").textContent = t.label;
    $("page-lead").textContent = t.lead;
    TABS.forEach((x) => $("pane-" + x.id).classList.toggle("hidden", x.id !== id));
    renderNav();
  }

  $("btn-preflight").onclick = async () => {
    await api("/api/preflight", {});
    await refresh();
    switchTab("check");
  };
  $("btn-iso-inspect").onclick = async () => {
    const r = await api("/api/iso/inspect", { path: $("burn-iso").value.trim() });
    if (!r.ok) { $("iso-info").textContent = "读取失败：" + r.error; return; }
    $("burn-label").value = r.info.label || "";
    $("iso-info").textContent = `检测到：UDF=${r.info.hasUDF ? r.info.udf : "无"} · ISO9660=${r.info.hasISO9660 ? r.info.iso9660 : "无"} · Joliet=${r.info.hasJoliet ? r.info.joliet : "无"}`;
  };
  $("btn-iso-relabel").onclick = async () => {
    const r = await api("/api/iso/relabel", { path: $("burn-iso").value.trim(), label: $("burn-label").value.trim() });
    $("iso-info").textContent = r.ok ? `已原地改写卷标为：${r.info.label}` : ("改写失败：" + r.error);
    refresh();
  };
  $("btn-burn-start").onclick = async () => {
    const r = await api("/api/burn", {
      backend: $("burn-backend").value,
      isoPath: $("burn-iso").value.trim(),
      drive: $("burn-drive").value.trim(),
      speedX: parseInt($("burn-speed").value, 10),
      verify: $("burn-verify").checked,
      finalize: $("burn-finalize").checked,
    });
    $("burn-msg").textContent = r.ok ? (r.mode === "imgburn" ? "已拉起 ImgBurn：" + r.cmd : "已启动 IMAPI2 后台刻录，请查看底层日志。") : ("启动失败：" + r.error);
    refresh();
  };
  $("btn-mk-iso").onclick = async () => {
    const r = await api("/api/iso/make", {
      srcDir: $("mk-src").value.trim(),
      outISO: $("mk-out").value.trim(),
      label: $("mk-label").value.trim(),
      format: $("mk-fmt").value,
      stripJunk: $("mk-strip").checked,
      genSHA256: $("mk-sha").checked,
      genSnowLotus: $("mk-lotus").checked,
    });
    if (!r.ok) alert(r.error);
    else switchTab("log");
    refresh();
  };
  $("btn-verify").onclick = async () => {
    $("ver-msg").textContent = "校验中，请稍候…";
    const r = await api("/api/verify", { drive: $("ver-drive").value.trim() });
    if (r.result) $("ver-msg").textContent = `完成：OK=${r.result.ok} FAIL=${r.result.fail} TOTAL=${r.result.total}`;
    else $("ver-msg").textContent = "校验失败：" + (r.error || "");
    refresh();
  };
  $("btn-ib-save").onclick = async () => {
    const r = await api("/api/imgburn/path", { path: $("ib-path").value.trim() });
    alert(r.ok ? "已识别 ImgBurn：" + r.path : r.error);
    refresh();
  };
  $("btn-log-copy").onclick = () => navigator.clipboard.writeText($("log-box").textContent);

  async function refresh() {
    const st = await api("/api/state");
    $("sb-imgburn").textContent = st.imgBurnPath ? "已就绪" : "未检测到";
    $("sb-imgburn").className = "badge " + (st.imgBurnPath ? "ok" : "");
    $("sb-task").textContent = st.taskStatus || "就绪";
    $("log-box").textContent = (st.logs || []).join("\n");
    $("usb-cmd").textContent = st.usbFixCmd || "";
    const pf = st.preflight || {};
    $("pf-summary").innerHTML = `
      <div class="stat"><div class="stat-k">电源状态</div><div class="stat-v">${esc(pf.acPower || "未体检")}</div></div>
      <div class="stat"><div class="stat-k">USB 选择性暂停</div><div class="stat-v">${esc(pf.usbSelectiveSuspend || "未体检")}</div></div>
      <div class="stat"><div class="stat-k">系统空闲睡眠</div><div class="stat-v">${esc(pf.sleepAC || "未体检")}</div></div>`;
    const drives = pf.drives || [];
    $("pf-drives").innerHTML = drives.length ? drives.map((d) => `
      <div class="drive-row">
        <strong>${esc(d.letter || "")} ${esc(d.caption || "")}</strong>
        <div class="hint">SCSI: ${esc(d.scsiVendor || "—")} ${esc(d.scsiProduct || "")} rev ${esc(d.scsiRev || "")} · 盘片状态：${esc(d.discStatus || (d.mediaLoaded ? "已载入" : "无盘片"))}</div>
      </div>`).join("") : `<div class="hint">当前未检测到光驱（插入 BP55EB40 后点击右上角「运行刻前体检」）。</div>`;
  }

  renderNav();
  switchTab("burn");
  refresh();
  setInterval(refresh, 1500);
})();
