const roleTabs = Array.from(document.querySelectorAll(".role-tab"));
const visitorView = document.querySelector("#visitorView");
const staffView = document.querySelector("#staffView");
const staffAuthPanel = document.querySelector("#staffAuthPanel");
const staffLayout = document.querySelector("#staffLayout");
const staffLoginForm = document.querySelector("#staffLoginForm");
const staffCodeInput = document.querySelector("#staffCodeInput");
const staffAuthStatus = document.querySelector("#staffAuthStatus");
const visitorForm = document.querySelector("#visitorForm");
const visitorFormStatus = document.querySelector("#visitorFormStatus");
const visitorCasePanel = document.querySelector("#visitorCasePanel");
const visitorCaseTitle = document.querySelector("#visitorCaseTitle");
const visitorStatus = document.querySelector("#visitorStatus");
const visitorCaseMeta = document.querySelector("#visitorCaseMeta");
const visitorApprovedMessage = document.querySelector("#visitorApprovedMessage");
const visitorMessages = document.querySelector("#visitorMessages");
const caseList = document.querySelector("#caseList");
const emptyDetail = document.querySelector("#emptyDetail");
const caseDetail = document.querySelector("#caseDetail");
const staffCaseTitle = document.querySelector("#staffCaseTitle");
const staffStatus = document.querySelector("#staffStatus");
const staffCaseMeta = document.querySelector("#staffCaseMeta");
const resourceList = document.querySelector("#resourceList");
const policyList = document.querySelector("#policyList");
const messageEditor = document.querySelector("#messageEditor");
const deliveryState = document.querySelector("#deliveryState");
const preparedEmailLink = document.querySelector("#preparedEmailLink");
const handoffReason = document.querySelector("#handoffReason");
const followUpNote = document.querySelector("#followUpNote");
const auditList = document.querySelector("#auditList");
const toast = document.querySelector("#toast");

const state = {
  role: "visitor",
  cases: [],
  selectedCaseId: "",
  selectedCase: null,
  visitorToken: "",
  staffToken: sessionStorage.getItem("saig-reception-staff-token") || "",
};

const startupQuery = new URLSearchParams(window.location.search);
if (startupQuery.get("demoReset") === "1") {
  sessionStorage.removeItem("saig-reception-staff-token");
  for (let index = sessionStorage.length - 1; index >= 0; index -= 1) {
    const key = sessionStorage.key(index);
    if (key?.startsWith("saig-reception:")) {
      sessionStorage.removeItem(key);
    }
  }
  state.staffToken = "";
  startupQuery.delete("demoReset");
  const queryText = startupQuery.toString();
  history.replaceState(
    null,
    "",
    `${window.location.pathname}${queryText ? `?${queryText}` : ""}${
      window.location.hash
    }`,
  );
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function notify(message) {
  toast.textContent = message;
  toast.hidden = false;
  clearTimeout(notify.timer);
  notify.timer = setTimeout(() => {
    toast.hidden = true;
  }, 3600);
}

async function api(path, options = {}, staff = false) {
  const headers = {
    "Content-Type": "application/json",
    ...(options.headers || {}),
  };
  if (staff) {
    if (!state.staffToken) {
      throw new Error("RECEPTION_STAFF_AUTH_REQUIRED");
    }
    headers.Authorization = `Bearer ${state.staffToken}`;
  }
  const response = await fetch(path, { ...options, headers });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    if (response.status === 401 && staff) {
      state.staffToken = "";
      sessionStorage.removeItem("saig-reception-staff-token");
      showStaffAuth("登录状态已失效，请重新输入接待员登录码。");
    }
    throw new Error(payload.detail || `HTTP_${response.status}`);
  }
  return payload;
}

function setRole(role) {
  state.role = role;
  roleTabs.forEach((tab) => {
    tab.classList.toggle("is-active", tab.dataset.role === role);
  });
  visitorView.hidden = role !== "visitor";
  staffView.hidden = role !== "staff";
  if (role === "staff") {
    showStaffAccess();
  }
}

function showStaffAuth(message = "请输入 Host 启动终端显示的接待员登录码。") {
  staffAuthPanel.hidden = false;
  staffLayout.hidden = true;
  staffAuthStatus.textContent = message;
}

async function showStaffAccess() {
  if (!state.staffToken) {
    showStaffAuth();
    return;
  }
  try {
    const payload = await api("/api/reception/staff/status", {}, true);
    if (!payload.authenticated) {
      throw new Error("RECEPTION_STAFF_AUTH_REQUIRED");
    }
    staffAuthPanel.hidden = true;
    staffLayout.hidden = false;
    await loadCases();
  } catch (error) {
    state.staffToken = "";
    sessionStorage.removeItem("saig-reception-staff-token");
    showStaffAuth(`登录状态无效：${String(error.message || error)}`);
  }
}

async function loginStaff(event) {
  event.preventDefault();
  const code = staffCodeInput.value.trim();
  if (!code) {
    staffAuthStatus.textContent = "请输入接待员登录码。";
    return;
  }
  try {
    const payload = await api("/api/reception/staff/login", {
      method: "POST",
      body: JSON.stringify({ code }),
    });
    state.staffToken = payload.access_token;
    sessionStorage.setItem(
      "saig-reception-staff-token",
      payload.access_token,
    );
    staffCodeInput.value = "";
    staffAuthStatus.textContent = "员工身份已验证。";
    await showStaffAccess();
  } catch (error) {
    staffAuthStatus.textContent = `登录失败：${String(error.message || error)}`;
  }
}

async function logoutStaff() {
  try {
    await api(
      "/api/reception/staff/logout",
      { method: "POST", body: "{}" },
      true,
    );
  } catch (_) {
  }
  state.staffToken = "";
  sessionStorage.removeItem("saig-reception-staff-token");
  state.cases = [];
  state.selectedCaseId = "";
  state.selectedCase = null;
  showStaffAuth("已退出接待工作台。");
}

function metaMarkup(items) {
  return items
    .map(
      ([label, value]) => `
        <div class="meta-item">
          <span>${escapeHtml(label)}</span>
          <strong>${escapeHtml(value || "未填写")}</strong>
        </div>
      `,
    )
    .join("");
}

function renderVisitorCase(caseItem) {
  visitorCasePanel.hidden = false;
  visitorCaseTitle.textContent = `接待事项 ${caseItem.case_id}`;
  visitorStatus.textContent = caseItem.status;
  visitorCaseMeta.innerHTML = metaMarkup([
    ["接待身份", caseItem.visitor_type],
    ["同行人数", `${caseItem.party_size} 人`],
    ["入口渠道", caseItem.channel],
    ["接待人员", caseItem.assigned_to || "等待分配"],
  ]);
  visitorApprovedMessage.textContent =
    caseItem.approved_message || "暂时还没有已批准消息。";
  visitorMessages.innerHTML =
    caseItem.messages.length > 0
      ? caseItem.messages
          .map(
            (message) => `
              <article class="message-item">
                <strong>${escapeHtml(message.channel)} · ${escapeHtml(message.status)}</strong>
                <p>${escapeHtml(message.text)}</p>
              </article>
            `,
          )
          .join("")
      : `<article class="message-item"><p>还没有下发消息。</p></article>`;
}

async function loadVisitorCase(caseId, token) {
  const payload = await api(
    `/api/reception/cases/${encodeURIComponent(caseId)}`,
    {
      headers: { "X-SAIG-Visitor-Token": token },
    },
  );
  renderVisitorCase(payload);
}

async function submitVisitorForm(event) {
  event.preventDefault();
  visitorFormStatus.textContent = "正在建立接待事项…";
  try {
    const body = {
      visitor_name: document.querySelector("#visitorName").value.trim(),
      organization: document.querySelector("#organization").value.trim(),
      contact: document.querySelector("#contact").value.trim(),
      visitor_type: document.querySelector("#visitorType").value,
      channel: document.querySelector("#channel").value,
      need: document.querySelector("#need").value.trim(),
      party_size: Number(document.querySelector("#partySize").value || 1),
      preferred_language: "zh-CN",
    };
    const payload = await api("/api/reception/cases", {
      method: "POST",
      body: JSON.stringify(body),
    });
    state.visitorToken = payload.visitor_token;
    sessionStorage.setItem(
      `saig-reception:${payload.case.case_id}`,
      payload.visitor_token,
    );
    await loadVisitorCase(payload.case.case_id, payload.visitor_token);
    visitorFormStatus.textContent = "接待事项已建立，等待接待工作台处理。";
    notify("接待事项已创建；这是本地演示，不会实际发送邮件或微信。");
  } catch (error) {
    visitorFormStatus.textContent = `创建失败：${String(error.message || error)}`;
  }
}

function statusChips(caseItem) {
  const chips = [
    `<span class="mini-chip">${escapeHtml(caseItem.channel)}</span>`,
    `<span class="mini-chip">${escapeHtml(caseItem.status)}</span>`,
  ];
  if (caseItem.sensitivity_flag) {
    chips.push(`<span class="mini-chip warn">敏感口径</span>`);
  }
  if (caseItem.priority === "HIGH") {
    chips.push(`<span class="mini-chip warn">高优先级</span>`);
  }
  return chips.join("");
}

function renderCaseList() {
  if (state.cases.length === 0) {
    caseList.innerHTML = `
      <article class="case-item">
        <strong>还没有接待事项</strong>
        <p>切换到“来访者”，提交一条演示需求。</p>
      </article>
    `;
    return;
  }
  caseList.innerHTML = state.cases
    .map(
      (caseItem) => `
        <button
          class="case-item ${caseItem.case_id === state.selectedCaseId ? "is-selected" : ""}"
          type="button"
          data-case-id="${escapeHtml(caseItem.case_id)}"
        >
          <strong>${escapeHtml(caseItem.visitor_name)} · ${escapeHtml(caseItem.organization || "个人访客")}</strong>
          <p>${escapeHtml(caseItem.need)}</p>
          <div class="case-meta">
            ${statusChips(caseItem)}
            <span class="mini-chip">${escapeHtml(caseItem.updated_at)}</span>
          </div>
        </button>
      `,
    )
    .join("");
  caseList.querySelectorAll("[data-case-id]").forEach((button) => {
    button.addEventListener("click", () => selectCase(button.dataset.caseId));
  });
}

function renderEvidence(container, items, kind) {
  if (!items || items.length === 0) {
    container.innerHTML = `
      <article class="evidence-item">
        <strong>暂未命中</strong>
        <p>${kind === "resource" ? "资源适配器需要更多关键词或人工查询。" : "没有高置信政策候选，转人工确认。"}</p>
      </article>
    `;
    return;
  }
  container.innerHTML = items
    .map(
      (item) => `
        <article class="evidence-item">
          <strong>${escapeHtml(item.title)}</strong>
          <p>${escapeHtml(item.value || item.public_summary || "")}</p>
          <div class="evidence-meta">
            <span class="mini-chip warn">${escapeHtml(item.freshness || item.version || "演示")}</span>
            <span class="mini-chip">${escapeHtml(item.source || item.policy_id || "")}</span>
          </div>
        </article>
      `,
    )
    .join("");
}

function renderStaffCase(caseItem) {
  state.selectedCase = caseItem;
  preparedEmailLink.hidden = true;
  preparedEmailLink.href = "#";
  emptyDetail.hidden = true;
  caseDetail.hidden = false;
  staffCaseTitle.textContent = `接待事项 ${caseItem.case_id}`;
  staffStatus.textContent = caseItem.status;
  staffCaseMeta.innerHTML = metaMarkup([
    ["来访身份", caseItem.visitor_type],
    ["单位", caseItem.organization || "个人访客"],
    ["联系方式", caseItem.contact_masked],
    ["人数", `${caseItem.party_size} 人`],
    ["入口渠道", caseItem.channel],
    ["负责人", caseItem.assigned_to || "等待分配"],
    ["更新", caseItem.updated_at],
    ["敏感标记", caseItem.sensitivity_flag ? "需要人工确认" : "无"],
  ]);
  renderEvidence(resourceList, caseItem.matched_resources, "resource");
  renderEvidence(policyList, caseItem.matched_policies, "policy");
  messageEditor.value = caseItem.draft_message || caseItem.approved_message;
  deliveryState.textContent =
    caseItem.delivery_status === "SIMULATED_SENT"
      ? `已通过 ${caseItem.delivery_channel} 模拟发送；没有连接真实消息平台。`
      : caseItem.delivery_status === "EMAIL_LINK_READY"
        ? "邮件入口已准备；系统没有观察到真实发送。"
      : caseItem.status === "APPROVED"
        ? "消息已批准，可以执行模拟发送。"
        : "尚未批准或发送。";
  document.querySelector("#sendEmail").disabled =
    caseItem.status !== "APPROVED";
  document.querySelector("#sendWechat").disabled =
    caseItem.status !== "APPROVED";
  document.querySelector("#prepareEmail").disabled =
    caseItem.status !== "APPROVED";
  document.querySelector("#approveMessage").disabled =
    !messageEditor.value.trim();
  loadAudit(caseItem.case_id);
}

async function loadCases() {
  try {
    const payload = await api("/api/reception/cases", {}, true);
    state.cases = payload.cases;
    if (
      !state.selectedCaseId ||
      !state.cases.some((item) => item.case_id === state.selectedCaseId)
    ) {
      state.selectedCaseId = state.cases[0]?.case_id || "";
    }
    renderCaseList();
    if (state.selectedCaseId) {
      await selectCase(state.selectedCaseId);
    }
  } catch (error) {
    notify(`读取接待事项失败：${String(error.message || error)}`);
  }
}

async function selectCase(caseId) {
  try {
    state.selectedCaseId = caseId;
    const caseItem = await api(
      `/api/reception/cases/${encodeURIComponent(caseId)}`,
      {},
      true,
    );
    renderCaseList();
    renderStaffCase(caseItem);
  } catch (error) {
    notify(`读取事项失败：${String(error.message || error)}`);
  }
}

async function runStaffAction(path, body, successMessage) {
  if (!state.selectedCaseId) {
    return;
  }
  try {
    const caseItem = await api(
      `/api/reception/cases/${encodeURIComponent(state.selectedCaseId)}${path}`,
      {
        method: "POST",
        body: JSON.stringify(body || {}),
      },
      true,
    );
    renderStaffCase(caseItem);
    state.cases = state.cases.map((item) =>
      item.case_id === caseItem.case_id
        ? {
            ...item,
            status: caseItem.status,
            assigned_to: caseItem.assigned_to,
            sensitivity_flag: caseItem.sensitivity_flag,
            updated_at: caseItem.updated_at,
          }
        : item,
    );
    renderCaseList();
    notify(successMessage);
  } catch (error) {
    notify(`操作失败：${String(error.message || error)}`);
  }
}

async function generateDraft() {
  await runStaffAction(
    "/draft",
    { assigned_to: "接待一组 · 陈接待" },
    "草稿已生成，必须人工批准后才能发送。",
  );
}

async function approveMessage() {
  const message = messageEditor.value.trim();
  if (!message) {
    notify("回复内容不能为空。");
    return;
  }
  await runStaffAction(
    "/approve",
    { message, assigned_to: "接待一组 · 陈接待" },
    "回复已批准，仍不会自动发送。",
  );
}

async function sendMessage(channel) {
  await runStaffAction(
    "/send",
    { channel },
    `${channel === "email" ? "邮件" : "微信"}模拟发送已记录；没有连接真实平台。`,
  );
  if (state.selectedCase) {
    const token = sessionStorage.getItem(
      `saig-reception:${state.selectedCase.case_id}`,
    );
    if (token) {
      loadVisitorCase(state.selectedCase.case_id, token).catch(() => {});
    }
  }
}

async function prepareEmail() {
  if (!state.selectedCaseId) {
    return;
  }
  try {
    const payload = await api(
      `/api/reception/cases/${encodeURIComponent(state.selectedCaseId)}/prepare-email`,
      {
        method: "POST",
        body: JSON.stringify({ subject: "" }),
      },
      true,
    );
    renderStaffCase(payload.case);
    preparedEmailLink.href = payload.mailto;
    preparedEmailLink.hidden = false;
    notify("邮件草稿已准备；系统未打开邮件客户端，也未发送。");
  } catch (error) {
    notify(`准备邮件失败：${String(error.message || error)}`);
  }
}

async function handoffCase() {
  const reason = handoffReason.value.trim();
  if (!reason) {
    notify("请填写转人工原因。");
    return;
  }
  await runStaffAction(
    "/handoff",
    { reason },
    "已标记人工接管，系统不会继续自动承诺。",
  );
}

async function followUpCase() {
  const note = followUpNote.value.trim();
  if (!note) {
    notify("请填写回访内容。");
    return;
  }
  await runStaffAction(
    "/follow-up",
    { note },
    "回访任务已建立。",
  );
}

async function loadAudit(caseId) {
  try {
    const payload = await api(
      `/api/reception/cases/${encodeURIComponent(caseId)}/audit`,
      {},
      true,
    );
    auditList.innerHTML = payload.events
      .slice()
      .reverse()
      .map(
        (event) => `
          <article class="audit-item">
            <strong>${escapeHtml(event.event_type)}</strong>
            <p>${escapeHtml(event.occurred_at)} · ${escapeHtml(event.state)}</p>
          </article>
        `,
      )
      .join("");
  } catch (error) {
    auditList.innerHTML = `<article class="audit-item"><p>${escapeHtml(String(error.message || error))}</p></article>`;
  }
}

roleTabs.forEach((tab) => {
  tab.addEventListener("click", () => setRole(tab.dataset.role));
});
staffLoginForm.addEventListener("submit", loginStaff);
visitorForm.addEventListener("submit", submitVisitorForm);
document.querySelector("#refreshCases").addEventListener("click", loadCases);
document.querySelector("#staffLogout").addEventListener("click", logoutStaff);
document.querySelector("#generateDraft").addEventListener("click", generateDraft);
document.querySelector("#approveMessage").addEventListener("click", approveMessage);
document.querySelector("#prepareEmail").addEventListener("click", prepareEmail);
document.querySelector("#sendEmail").addEventListener("click", () => sendMessage("email"));
document.querySelector("#sendWechat").addEventListener("click", () => sendMessage("wechat"));
document.querySelector("#handoffButton").addEventListener("click", handoffCase);
document.querySelector("#followUpButton").addEventListener("click", followUpCase);
document.querySelector("#refreshAudit").addEventListener("click", () => {
  if (state.selectedCaseId) {
    loadAudit(state.selectedCaseId);
  }
});
messageEditor.addEventListener("input", () => {
  document.querySelector("#approveMessage").disabled = !messageEditor.value.trim();
});

const initialCase = startupQuery.get("case");
if (initialCase) {
  const token = sessionStorage.getItem(`saig-reception:${initialCase}`);
  if (token) {
    loadVisitorCase(initialCase, token).catch((error) => {
      visitorFormStatus.textContent = `读取事项失败：${String(error.message || error)}`;
    });
  }
}
