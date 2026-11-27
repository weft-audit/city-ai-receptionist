(() => {
  "use strict";

  const scenarioData = {
    route: {
      prompt: "我下午有三小时，从江汉路出发，想少走路，别跨江。",
      answer: [
        "可以。我先把位置前提锁定为“江汉路步行街附近”，今天是下午，三小时总预算，优先少走路并避免跨江。",
        "建议走一条汉口旧城慢行线：江汉路—黎黄陂路—汉口江滩。景点之间以步行和短程公交为主，保留 25 分钟机动时间。",
        "这是静态示例路线，不代表实时客流、天气或开放状态。地图入口只准备搜索，不会替您叫车或下单。",
      ],
      time: "静态示例 · 14:06",
      card: {
        image: "media/knowledge_jianghan_customs.jpg",
        alt: "汉口历史风貌原创示意",
        badge: "路线卡 · 原创示意",
        title: "汉口旧城慢行线 · 约 165 分钟",
        lines: [
          ["江汉路", "起点确认 · 步行 8 分钟"],
          ["黎黄陂路", "街区讲解与休息 · 约 45 分钟"],
          ["汉口江滩", "江景收尾 · 预留返程 25 分钟"],
        ],
        meta: ["少走路", "不跨江", "15:00—18:00", "含机动时间"],
        evidence: [
          "时间与位置来自当前静态场景，不是实时定位。",
          "路线来自本地路线种子，未查询实时交通、营业和预约状态。",
          "用户确认目的地后，产品端才准备一次地图搜索入口。",
        ],
      },
    },
    community: {
      prompt: "数命 SPU 社区是什么？",
      answer: [
        "数命 SPU 社区可以理解为“AI 与数字生活作品的展示、交流与落地空间”。讲解时应把社区空间、社区活动、具体项目状态和招商政策分开说明。",
        "当前静态页只展示项目整理过的公开概念与示意，不把历史材料写成今天仍在发生的实时招募、优惠或活动。",
      ],
      time: "静态示例 · 14:09",
      card: {
        image: "media/knowledge_community_zhiminli.jpg",
        alt: "社区公共空间原创示意",
        badge: "知识卡 · 原创示意",
        title: "社区、SPU 与 SAIG 的关系",
        lines: [
          ["社区", "提供交流、展示与协作的公共空间"],
          ["SPU", "把一种数字生活作品或服务组织成可理解单元"],
          ["SAIG", "通过接待、讲解与任务编排连接用户需求"],
        ],
        meta: ["本地知识", "概念解释", "非实时政策"],
        evidence: [
          "地方与项目名称按赛事材料可核验范围使用。",
          "招募、费用、运营时间和入驻条件需向官方实时确认。",
          "示意图为项目原创，不是活动现场或官方视觉素材。",
        ],
      },
    },
    rail: {
      prompt: "从武汉去南京，明天下午想坐高铁。",
      answer: [
        "我先给出一个静态候选框架：从武汉站出发、目的地南京南、明天下午出发、偏好高铁。",
        "下面车次和时间均为界面演示数据，不是 12306 实时余票或最终票价。产品端会改为实时查询，并始终提供官方来源。",
        "您可以继续补充“上午还是下午、预算、同行老人儿童、是否少换乘”，路线会在同一任务内更新，而不是重新开始。",
      ],
      time: "静态示例 · 14:13",
      card: {
        image: "media/knowledge_yellow_crane.jpg",
        alt: "武汉城市意象原创示意",
        badge: "交通卡 · 静态示例",
        title: "武汉 → 南京 · 下午候选",
        lines: [
          ["G示例 01", "14:06—17:24 · 武汉站 → 南京南"],
          ["G示例 02", "15:12—18:37 · 武汉站 → 南京南"],
          ["G示例 03", "16:18—19:31 · 武汉站 → 南京南"],
        ],
        meta: ["非实时", "不含票价", "以 12306 为准"],
        evidence: [
          "本卡没有连接 12306，也没有抓取实时余票。",
          "示例时间只用于说明交付卡结构，不能用于购票决策。",
          "正式产品只提供官方查询入口，不自动下单或付款。",
        ],
      },
    },
    fallback: {
      answer: [
        "这个静态体验只内置了三组预置场景，因此不会把您的输入发送给模型，也不能生成新的实时答案。",
        "您可以试试页面下方的“三小时怎么安排”“数命 SPU 社区是什么”或“去南京怎么坐高铁”。完整实时对话在 Windows 和 HarmonyOS 产品端体验。",
      ],
      time: "静态示例 · 未联网",
    },
  };

  const conversation = document.querySelector("#conversation");
  const composer = document.querySelector("#composer");
  const input = document.querySelector("#message-input");
  const locationLabel = document.querySelector("#location-label");
  const scenarioButtons = [...document.querySelectorAll(".scenario")];
  const promptButtons = [...document.querySelectorAll("[data-prompt]")];
  const newSessionButton = document.querySelector("#new-session");
  const clearSessionButton = document.querySelector("#clear-session");
  const dialog = document.querySelector("#clear-dialog");
  const cancelClearButton = document.querySelector("#cancel-clear");
  const confirmClearButton = document.querySelector("#confirm-clear");
  const toast = document.querySelector("#toast");
  let toastTimer = 0;
  let responseTimer = 0;
  let pending = false;

  function element(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text != null) node.textContent = text;
    return node;
  }

  function buildBubble(lines) {
    const bubble = element("div", "bubble");
    for (const line of lines) {
      bubble.append(element("p", "", line));
    }
    return bubble;
  }

  function buildDeliveryCard(card) {
    const root = element("section", "delivery-card");
    const visual = element("div", "delivery-visual");
    const image = element("img");
    image.src = card.image;
    image.alt = card.alt;
    visual.append(image, element("span", "delivery-badge", card.badge));

    const content = element("div", "delivery-content");
    content.append(element("h3", "", card.title));
    for (const [title, description] of card.lines) {
      const line = element("div", "route-line");
      line.append(element("i"), element("span", "", `${title} · ${description}`));
      content.append(line);
    }

    const meta = element("div", "delivery-meta");
    for (const item of card.meta) {
      meta.append(element("span", "", item));
    }
    content.append(meta);

    const details = element("details", "evidence");
    details.append(element("summary", "", "依据、假设与边界"));
    const list = element("ul");
    for (const item of card.evidence) {
      list.append(element("li", "", item));
    }
    details.append(list);
    content.append(details);
    root.append(visual, content);
    return root;
  }

  function appendUserMessage(text) {
    const article = element("article", "message user");
    const body = element("div", "message-body");
    body.append(buildBubble([text]), element("div", "message-time", "刚刚 · 本页输入"));
    article.append(body);
    conversation.append(article);
  }

  function appendAssistantMessage(data) {
    const article = element("article", "message assistant");
    const avatar = element("div", "message-avatar");
    const avatarMark = element("span", "avatar-initials");
    avatarMark.textContent = "AI";
    avatarMark.setAttribute("aria-hidden", "true");
    avatar.append(avatarMark);

    const body = element("div", "message-body");
    const bubble = buildBubble(data.answer);
    if (data.card) bubble.append(buildDeliveryCard(data.card));
    body.append(bubble, element("div", "message-time", data.time));
    article.append(avatar, body);
    conversation.append(article);
  }

  function appendTyping() {
    const article = element("article", "message assistant");
    const avatar = element("div", "message-avatar");
    const avatarMark = element("span", "avatar-initials");
    avatarMark.textContent = "AI";
    avatarMark.setAttribute("aria-hidden", "true");
    avatar.append(avatarMark);
    const body = element("div", "message-body");
    const bubble = element("div", "bubble");
    const typing = element("span", "typing");
    typing.setAttribute("aria-label", "正在生成静态示例");
    typing.append(element("i"), element("i"), element("i"));
    bubble.append(typing);
    body.append(bubble);
    article.append(avatar, body);
    conversation.append(article);
    return article;
  }

  function scrollToLatest() {
    conversation.scrollTop = conversation.scrollHeight;
  }

  function showToast(message) {
    clearTimeout(toastTimer);
    toast.textContent = message;
    toast.classList.add("is-visible");
    toastTimer = setTimeout(() => toast.classList.remove("is-visible"), 2200);
  }

  function setActiveScenario(key) {
    for (const button of scenarioButtons) {
      button.classList.toggle("is-active", button.dataset.scenario === key);
    }
  }

  function detectScenario(text) {
    const normalized = text.trim().toLowerCase();
    if (/路线|三小时|江汉路|少走|跨江|怎么安排/.test(normalized)) return "route";
    if (/数命|spu|社区|saig/.test(normalized)) return "community";
    if (/高铁|南京|火车|12306|车次|出行/.test(normalized)) return "rail";
    return "fallback";
  }

  function respond(text, key) {
    if (pending) {
      showToast("请等当前示例回复完成");
      return;
    }
    if (!text.trim()) {
      input.focus();
      return;
    }

    pending = true;
    clearTimeout(responseTimer);
    appendUserMessage(text.trim());
    setActiveScenario(key);
    if (key === "route") locationLabel.textContent = "武汉 · 江汉路附近（模拟）";
    if (key === "community") locationLabel.textContent = "武汉 · 社区知识（本地示例）";
    if (key === "rail") locationLabel.textContent = "武汉站 → 南京南（静态示例）";
    const typing = appendTyping();
    scrollToLatest();

    responseTimer = setTimeout(() => {
      typing.remove();
      appendAssistantMessage(scenarioData[key]);
      pending = false;
      scrollToLatest();
    }, 720);
  }

  function resetConversation(notice) {
    clearTimeout(responseTimer);
    pending = false;
    conversation.replaceChildren();

    const article = element("article", "message assistant welcome");
    const avatar = element("div", "message-avatar");
    const avatarMark = element("span", "avatar-initials");
    avatarMark.textContent = "AI";
    avatarMark.setAttribute("aria-hidden", "true");
    avatar.append(avatarMark);
    const body = element("div", "message-body");
    body.append(
      buildBubble(["您好，我是城市接待员。这个页面用预置内容展示 SAIG 的交互方式，不会把您输入的文字发送到任何服务器。"]),
      element("div", "message-time", "示例 · 无需联网"),
    );
    article.append(avatar, body);
    conversation.append(article);
    locationLabel.textContent = "武汉 · 江汉路附近（模拟）";
    setActiveScenario("route");
    input.value = "";
    if (notice) showToast(notice);
  }

  for (const button of scenarioButtons) {
    button.addEventListener("click", () => {
      const key = button.dataset.scenario;
      const data = scenarioData[key];
      respond(data.prompt, key);
    });
  }

  for (const button of promptButtons) {
    button.addEventListener("click", () => {
      const key = button.dataset.prompt;
      const data = scenarioData[key];
      respond(data.prompt, key);
    });
  }

  composer.addEventListener("submit", (event) => {
    event.preventDefault();
    const text = input.value.trim();
    respond(text, detectScenario(text));
    input.value = "";
  });

  newSessionButton.addEventListener("click", () => {
    resetConversation("已建立新的静态会话；旧示例消息已清空");
  });

  clearSessionButton.addEventListener("click", () => {
    dialog.hidden = false;
    cancelClearButton.focus();
  });

  cancelClearButton.addEventListener("click", () => {
    dialog.hidden = true;
    clearSessionButton.focus();
  });

  confirmClearButton.addEventListener("click", () => {
    dialog.hidden = true;
    resetConversation("当前静态会话已清除");
    clearSessionButton.focus();
  });

  dialog.addEventListener("click", (event) => {
    if (event.target === dialog) {
      dialog.hidden = true;
      clearSessionButton.focus();
    }
  });

  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !dialog.hidden) {
      dialog.hidden = true;
      clearSessionButton.focus();
    }
  });
})();
